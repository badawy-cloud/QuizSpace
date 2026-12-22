// @vitest-environment jsdom
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import React from 'react';
import { act, cleanup, render } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  QuizCompanion,
  useAnswerCompanion,
  COMPANION_ANALYSE_FLOOR_MS,
  COMPANION_STOP_MS,
  type CompanionOutcome,
  type CompanionPhase,
} from './QuizCompanion';

function Probe({
  pickedAt,
  outcome,
  questionKey = 0,
}: {
  pickedAt: number | null;
  outcome: CompanionOutcome;
  questionKey?: number;
}) {
  const phase = useAnswerCompanion({ questionKey, pickedAt, outcome });
  return <div data-testid="phase" data-phase={phase} />;
}

const phaseOf = (container: HTMLElement): CompanionPhase =>
  container.querySelector('[data-testid="phase"]')!.getAttribute('data-phase') as CompanionPhase;

beforeEach(() => {
  vi.useFakeTimers();
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe('useAnswerCompanion', () => {
  it('بيبدأ شغال، بيقف أول ما المستخدم يختار، وبعدين يحلّل', () => {
    const { container, rerender } = render(<Probe pickedAt={null} outcome="none" />);
    expect(phaseOf(container)).toBe('working');

    const pickedAt = performance.now();
    rerender(<Probe pickedAt={pickedAt} outcome="none" />);
    expect(phaseOf(container)).toBe('stopped');

    act(() => {
      vi.advanceTimersByTime(COMPANION_STOP_MS - 10);
    });
    expect(phaseOf(container)).toBe('stopped');

    act(() => {
      vi.advanceTimersByTime(20);
    });
    expect(phaseOf(container)).toBe('analysing');
  });

  it('الحكم اللي بييجي بسرعة بيستنى أقل مدة تحليل قبل ما يظهر', () => {
    const { container, rerender } = render(<Probe pickedAt={null} outcome="none" />);
    const pickedAt = performance.now();
    rerender(<Probe pickedAt={pickedAt} outcome="pending" />);
    act(() => {
      vi.advanceTimersByTime(COMPANION_STOP_MS);
    });
    expect(phaseOf(container)).toBe('analysing');

    // السيرفر رد فورًا: التحليل لسه بياخد وقته الحقيقي.
    rerender(<Probe pickedAt={pickedAt} outcome="correct" />);
    act(() => {
      vi.advanceTimersByTime(COMPANION_ANALYSE_FLOOR_MS - 100);
    });
    expect(phaseOf(container)).toBe('analysing');

    act(() => {
      vi.advanceTimersByTime(150);
    });
    expect(phaseOf(container)).toBe('right');
  });

  it('الحكم اللي بيتأخر بيتعرض على طول من غير ما يستنى تاني', () => {
    const { container, rerender } = render(<Probe pickedAt={null} outcome="none" />);
    const pickedAt = performance.now();
    rerender(<Probe pickedAt={pickedAt} outcome="pending" />);
    act(() => {
      vi.advanceTimersByTime(COMPANION_STOP_MS + COMPANION_ANALYSE_FLOOR_MS + 500);
    });
    expect(phaseOf(container)).toBe('analysing');

    rerender(<Probe pickedAt={pickedAt} outcome="wrong" />);
    expect(phaseOf(container)).toBe('wrong');
  });

  it('الغلط والتعذّر والسؤال اللي بيتسجّل من غير تصحيح', () => {
    const wrong = render(<Probe pickedAt={null} outcome="none" />);
    const pickedAt = performance.now();
    wrong.rerender(<Probe pickedAt={pickedAt} outcome="failed" />);
    act(() => {
      vi.advanceTimersByTime(COMPANION_STOP_MS + COMPANION_ANALYSE_FLOOR_MS + 10);
    });
    expect(phaseOf(wrong.container)).toBe('failed');
    wrong.unmount();

    const recorded = render(<Probe pickedAt={null} outcome="none" />);
    recorded.rerender(<Probe pickedAt={performance.now()} outcome="recorded" />);
    expect(phaseOf(recorded.container)).toBe('stopped');
    act(() => {
      vi.advanceTimersByTime(COMPANION_STOP_MS + 10);
    });
    expect(phaseOf(recorded.container)).toBe('resting');
  });

  it('سؤال جديد بيرجّع كوزمو للشغل مهما كانت حالة اللي قبله', () => {
    const { container, rerender } = render(<Probe pickedAt={null} outcome="none" questionKey={0} />);
    const pickedAt = performance.now();
    rerender(<Probe pickedAt={pickedAt} outcome="correct" questionKey={0} />);
    act(() => {
      vi.advanceTimersByTime(COMPANION_STOP_MS + COMPANION_ANALYSE_FLOOR_MS + 10);
    });
    expect(phaseOf(container)).toBe('right');

    rerender(<Probe pickedAt={null} outcome="none" questionKey={1} />);
    expect(phaseOf(container)).toBe('working');
  });
});

describe('QuizCompanion', () => {
  beforeEach(() => {
    // jsdom مابيشغّلش فيديو: بنستبدل play/pause عشان نقدر نشوف النداءات.
    Object.defineProperty(window.HTMLMediaElement.prototype, 'play', {
      configurable: true,
      value: vi.fn().mockResolvedValue(undefined),
    });
    Object.defineProperty(window.HTMLMediaElement.prototype, 'pause', {
      configurable: true,
      value: vi.fn(),
    });
  });

  it('كل مرحلة بترسم صورتها وحلقتها', () => {
    const cases: Array<[CompanionPhase, string]> = [
      ['analysing', 'thinking.webp'],
      ['resting', 'idle.webp'],
      ['right', 'celebrate.webp'],
      ['wrong', 'wrong.webp'],
      ['failed', 'error.webp'],
    ];
    for (const [phase, image] of cases) {
      const { container, unmount } = render(<QuizCompanion phase={phase} />);
      const card = container.querySelector('.qc');
      expect(card?.getAttribute('data-companion-phase')).toBe(phase);
      expect(container.querySelector('img')?.getAttribute('src')).toContain(image);
      unmount();
    }
  });

  it('وقت الشغل الفيديو بيلف، وأول ما يقف بيتعمله pause فورًا', () => {
    const { container, rerender } = render(<QuizCompanion phase="working" />);
    const video = container.querySelector('video');
    expect(video?.getAttribute('src')).toContain('mascot/videos/working.mp4');
    // الحلقة مالهاش loop: التشغيل والإيقاف بيتحكموا من الساعة الحقيقية.
    expect(video?.hasAttribute('loop')).toBe(false);

    rerender(<QuizCompanion phase="stopped" />);
    expect(window.HTMLMediaElement.prototype.pause).toHaveBeenCalled();
  });

  it('حرف الاختيار بيظهر على ورقة التحليل بس', () => {
    const analysing = render(<QuizCompanion phase="analysing" pickLabel="ب" />);
    expect(analysing.container.querySelector('.qc__chip')?.textContent).toBe('ب');
    analysing.unmount();

    const working = render(<QuizCompanion phase="working" pickLabel="ب" />);
    expect(working.container.querySelector('.qc__chip')).toBeNull();
  });

  it('الـCSS بيحترم تقليل الحركة وبيحوّط الصورة في نافذة بيضة', () => {
    const css = readFileSync(resolve(__dirname, 'quizCompanion.css'), 'utf8');
    expect(css).toContain('@media (prefers-reduced-motion: reduce)');
    expect(css).toContain('animation: none !important');
    expect(css).toContain('.qc__stage');
    expect(css).toContain('background: #ffffff');
  });
});
