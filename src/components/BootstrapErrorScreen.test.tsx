// @vitest-environment jsdom
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import BootstrapErrorScreen from './BootstrapErrorScreen';

afterEach(cleanup);

describe('the screen shown when the app cannot finish starting', () => {
  it('says what happened in Arabic and offers a retry', () => {
    const onRetry = vi.fn();
    render(<BootstrapErrorScreen lang="ar" failures={1} onRetry={onRetry} />);

    expect(screen.getByRole('heading', { name: 'تعذر تجهيز الصفحة' })).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'إعادة المحاولة' }));
    expect(onRetry).toHaveBeenCalledTimes(1);
  });

  it('says more after a second failed attempt, and still offers a way out', () => {
    render(<BootstrapErrorScreen lang="ar" failures={2} onRetry={() => undefined} />);

    expect(screen.getByRole('heading', { name: 'السيرفر مش بيرد علينا دلوقتي' })).toBeTruthy();
    expect(document.querySelector('a[href="https://wa.me/201018995002"]')).toBeTruthy();
    expect(document.querySelector('a[href="mailto:youssefbadawy5002@gmail.com"]')).toBeTruthy();
  });

  it('shows no error code and no stack trace', () => {
    render(<BootstrapErrorScreen lang="ar" failures={2} onRetry={() => undefined} />);
    const text = document.body.textContent || '';
    expect(text).not.toMatch(/BOOTSTRAP_TIMEOUT|Error:|undefined|at \w+\./);
  });
});
