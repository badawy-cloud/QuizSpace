// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, render, screen, waitFor } from '@testing-library/react';
import { fireEvent } from '@testing-library/dom';
import { postFeedback } from './AppFeedback';
import FeedbackWidget from './FeedbackWidget';

// jsdom has no layout observers; the panel uses them only to notice its own size and scroll.
class NoopObserver {
  observe() {}
  unobserve() {}
  disconnect() {}
}
(globalThis as unknown as { ResizeObserver: unknown }).ResizeObserver = NoopObserver;
(globalThis as unknown as { IntersectionObserver: unknown }).IntersectionObserver = NoopObserver;
if (!window.matchMedia) {
  (window as unknown as { matchMedia: unknown }).matchMedia = () => ({ matches: false, addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {} });
}

const mockFetchWithAuth = vi.fn();
vi.mock('../../lib/authFetch', () => ({ fetchWithAuth: (...args: unknown[]) => mockFetchWithAuth(...args) }));

afterEach(() => {
  cleanup();
  mockFetchWithAuth.mockReset();
});

const payload = {
  kind: 'bug' as const,
  message: 'الزر مش شغال',
  url: 'https://www.quiz-space.live/#/home',
  title: 'الرئيسية',
  viewport: '390×844',
  userAgent: 'test',
  sentAt: '2026-12-26T10:33:00.000Z',
};

describe('sending feedback from inside the app', () => {
  it('posts through the authenticated fetch, not a bare one', async () => {
    mockFetchWithAuth.mockResolvedValue(new Response('{"ok":true}', { status: 200 }));
    await postFeedback('https://worker.example/api/feedback', payload);
    expect(mockFetchWithAuth).toHaveBeenCalledTimes(1);
    const [url, init] = mockFetchWithAuth.mock.calls[0] as [string, RequestInit];
    expect(url).toBe('https://worker.example/api/feedback');
    expect(init.method).toBe('POST');
    expect((init.headers as Record<string, string>)['content-type']).toBe('application/json');
    expect(JSON.parse(String(init.body)).message).toBe('الزر مش شغال');
  });

  it('carries the status on the error so a session problem is not reported as a send failure', async () => {
    mockFetchWithAuth.mockResolvedValue(new Response('{"error":"Authentication required"}', { status: 401 }));
    await expect(postFeedback('https://worker.example/api/feedback', payload)).rejects.toMatchObject({ code: 401 });
  });

  it('says the session ended, not "it did not send", when the worker answers 401', async () => {
    render(
      <FeedbackWidget
        lang="ar"
        defaultOpen
        onSubmit={async () => { throw Object.assign(new Error('401'), { code: 401 }); }}
      />,
    );
    const field = screen.getByPlaceholderText('إيه اللي حصل، وإيه اللي كنت متوقعه؟');
    fireEvent.change(field, { target: { value: 'الزر مش شغال' } });
    fireEvent.click(screen.getByRole('button', { name: /إرسال/ }));
    await waitFor(() => expect(screen.getByText('جلستك خلصت. سجّل الدخول وابعت تاني.')).toBeTruthy());
  });

  it('still says "it did not send" for a real failure', async () => {
    render(
      <FeedbackWidget
        lang="ar"
        defaultOpen
        onSubmit={async () => { throw new Error('502'); }}
      />,
    );
    const field = screen.getByPlaceholderText('إيه اللي حصل، وإيه اللي كنت متوقعه؟');
    fireEvent.change(field, { target: { value: 'الزر مش شغال' } });
    fireEvent.click(screen.getByRole('button', { name: /إرسال/ }));
    await waitFor(() => expect(screen.getByText('ماوصلتش. جرّب تاني.')).toBeTruthy());
  });
});
