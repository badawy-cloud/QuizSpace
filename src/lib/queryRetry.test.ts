import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { QUERY_RETRY_LIMIT, queryRetryDelayMs, shouldRetryQuery } from './queryRetry';

/**
 * A failing poll must not become four attempts a minute.
 *
 * These are the codes the database uses when the answer will not change by asking again. Each
 * attempt of a heavy read costs the database disk before it fails, so retrying a statement timeout
 * is how a slow minute turns into a bad hour.
 */
describe('shouldRetryQuery', () => {
  it('retries a dropped connection once, then stops', () => {
    const networkError = new TypeError('Failed to fetch');
    expect(shouldRetryQuery(0, networkError)).toBe(true);
    expect(shouldRetryQuery(1, networkError)).toBe(false);
    expect(shouldRetryQuery(2, networkError)).toBe(false);
  });

  it('never retries a statement timeout', () => {
    expect(shouldRetryQuery(0, { code: '57014', message: 'canceling statement due to statement timeout' })).toBe(false);
  });

  it('never retries a refusal or a missing relation', () => {
    expect(shouldRetryQuery(0, { code: '42501', message: 'permission denied for table quizzes' })).toBe(false);
    expect(shouldRetryQuery(0, { code: '42P01', message: 'relation does not exist' })).toBe(false);
  });

  it('never retries a database that is already out of connections', () => {
    expect(shouldRetryQuery(0, { code: '53300', message: 'remaining connection slots are reserved' })).toBe(false);
    expect(shouldRetryQuery(0, { code: '53400', message: 'configuration limit exceeded' })).toBe(false);
  });

  it('treats an error without a code as retryable once', () => {
    expect(shouldRetryQuery(0, new Error('gateway timeout'))).toBe(true);
    expect(shouldRetryQuery(0, null)).toBe(true);
  });

  it('allows exactly one retry in total', () => {
    expect(QUERY_RETRY_LIMIT).toBe(1);
  });
});

describe('queryRetryDelayMs', () => {
  it('waits a second, then longer, and never longer than eight seconds', () => {
    expect(queryRetryDelayMs(0)).toBe(1_000);
    expect(queryRetryDelayMs(1)).toBe(2_000);
    expect(queryRetryDelayMs(9)).toBe(8_000);
  });
});

describe('the query client uses it', () => {
  it('sets the retry policy on every query instead of taking the library default', () => {
    const main = readFileSync(new URL('../main.tsx', import.meta.url), 'utf8');
    expect(main).toContain('retry: shouldRetryQuery');
    expect(main).toContain('retryDelay: queryRetryDelayMs');
  });
});
