import { describe, expect, it, afterEach, vi } from 'vitest';
import { ocrPages } from './cosmoOcr';
import { callAiWithFallback, auditGeneratedSection } from './extraction/aiPipeline';
import { SCANNED_OCR_UNAVAILABLE_AR, personalMuseFileMode } from './personalFileGate';
import { fileJobErrorMessage, scannedOcrUnavailableFileError } from './extraction/fileJobErrors';

const personal = { PERSONAL_MUSE_GATEWAY_MODE: '1', XKIRO_API_KEY: 'test-key', GEMINI_API_KEY: 'test-key' } as any;

afterEach(() => { vi.unstubAllGlobals(); });

describe('personal-Muse file gate', () => {
  it('recognises only the personal mode flag', () => {
    expect(personalMuseFileMode(personal)).toBe(true);
    expect(personalMuseFileMode({ PERSONAL_MUSE_GATEWAY_MODE: 'true' })).toBe(true);
    expect(personalMuseFileMode({})).toBe(false);
    expect(personalMuseFileMode(null)).toBe(false);
  });

  it('never sends a scanned page to a provider in personal mode, and says so in Arabic', async () => {
    const fetchMock = vi.fn(async () => { throw new Error('provider must not be called'); });
    vi.stubGlobal('fetch', fetchMock);
    const result = await ocrPages(personal, [{ page: 1, data: 'aGVsbG8=', mimeType: 'image/jpeg' }]);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(result.failed).toEqual([1]);
    expect(result.failures[0].message).toBe(SCANNED_OCR_UNAVAILABLE_AR);
  });

  it('still passes text-layer pages through untouched in personal mode', async () => {
    const fetchMock = vi.fn(async () => { throw new Error('provider must not be called'); });
    vi.stubGlobal('fetch', fetchMock);
    const result = await ocrPages(personal, [{ page: 1, text: 'نص الصفحة الأصلي' }]);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(result.pages[0].text).toBe('نص الصفحة الأصلي');
    expect(result.failed).toEqual([]);
  });

  it('closes the extraction/generation provider fallback in personal mode', async () => {
    const fetchMock = vi.fn(async () => { throw new Error('provider must not be called'); });
    vi.stubGlobal('fetch', fetchMock);
    await expect(callAiWithFallback(personal, [{ role: 'user', content: 'member file text' }], [])).rejects.toThrow(/مش هنبعت محتوى ملفك/);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('skips the external answer audit in personal mode even when switched on', async () => {
    const fetchMock = vi.fn(async () => { throw new Error('provider must not be called'); });
    vi.stubGlobal('fetch', fetchMock);
    const questions = [{ text: 'Q?', options: ['A', 'B'], correctAnswer: 'A', correctIndex: 0 }];
    const result = await auditGeneratedSection({ ...personal, EXTRACTION_ANSWER_AUDIT: '1' }, 'source chunk', questions);
    expect(result.ran).toBe(false);
    expect(result.questions).toBe(questions);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('gives the member the scanned sentence, not an internal kind', () => {
    expect(fileJobErrorMessage(scannedOcrUnavailableFileError('scan'), 'generate')).toBe(SCANNED_OCR_UNAVAILABLE_AR);
    expect(fileJobErrorMessage(scannedOcrUnavailableFileError('scan'), 'literal')).toBe(SCANNED_OCR_UNAVAILABLE_AR);
  });
});
