// @vitest-environment jsdom
import React from 'react';
import { act, cleanup, render } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// The banner's own work: one read on mount, then nothing at all until a job is running. It used to
// ask the worker every 15 seconds for as long as the app was open, which is 240 calls an hour from a
// banner that is empty most of the time, on a phone paying for that data.
const listActiveExtractionJobs = vi.fn();

vi.mock('../services/aiWorkerClient', () => ({
  listActiveExtractionJobs: (...args: unknown[]) => listActiveExtractionJobs(...args),
  controlExtractionJob: vi.fn(async () => ({})),
  clearRememberedExtractionJobId: vi.fn(),
}));

import ProcessingCenterBanner from './ProcessingCenterBanner';

const job = (id: string, status: string) => ({
  id,
  status,
  createdAt: new Date().toISOString(),
  updatedAt: new Date().toISOString(),
  sourceFileName: `file-${id}.pdf`,
});

async function settle() {
  await act(async () => {
    await Promise.resolve();
  });
}

describe('the processing center banner', () => {
  beforeEach(() => {
    listActiveExtractionJobs.mockReset();
    vi.useFakeTimers();
  });

  afterEach(() => {
    cleanup();
    vi.useRealTimers();
  });

  it('does not poll the worker while there is no job to watch', async () => {
    listActiveExtractionJobs.mockResolvedValue([]);

    render(<ProcessingCenterBanner lang="ar" enabled onOpenCreator={() => undefined} />);
    await settle();

    const afterMount = listActiveExtractionJobs.mock.calls.length;
    expect(afterMount).toBe(1);

    await act(async () => {
      vi.advanceTimersByTime(120_000);
      await Promise.resolve();
    });

    // Two minutes idle: no timer may fire. The old code asked 8 more times in this window.
    expect(listActiveExtractionJobs.mock.calls.length).toBe(afterMount);
  });

  it('polls while a job is running, and stops once it finishes', async () => {
    listActiveExtractionJobs.mockResolvedValue([job('job-1', 'processing')]);

    render(<ProcessingCenterBanner lang="ar" enabled onOpenCreator={() => undefined} />);
    await settle();
    const afterMount = listActiveExtractionJobs.mock.calls.length;

    await act(async () => {
      vi.advanceTimersByTime(30_000);
      await Promise.resolve();
    });
    expect(listActiveExtractionJobs.mock.calls.length).toBeGreaterThan(afterMount);

    listActiveExtractionJobs.mockResolvedValue([job('job-1', 'complete')]);
    await act(async () => {
      vi.advanceTimersByTime(15_000);
      await Promise.resolve();
    });
    const afterFinish = listActiveExtractionJobs.mock.calls.length;

    await act(async () => {
      vi.advanceTimersByTime(60_000);
      await Promise.resolve();
    });
    expect(listActiveExtractionJobs.mock.calls.length).toBe(afterFinish);
  });

  it('asks immediately when this tab creates a job, without waiting for a timer', async () => {
    listActiveExtractionJobs.mockResolvedValue([]);

    render(<ProcessingCenterBanner lang="ar" enabled onOpenCreator={() => undefined} />);
    await settle();
    const afterMount = listActiveExtractionJobs.mock.calls.length;

    await act(async () => {
      window.dispatchEvent(new CustomEvent('quizspace:extraction-job-created', { detail: { jobId: 'job-2' } }));
      await Promise.resolve();
    });

    expect(listActiveExtractionJobs.mock.calls.length).toBe(afterMount + 1);
  });
});
