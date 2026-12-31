import { describe, expect, it } from 'vitest';
import { cosmoUserImageSrc, isStandaloneCosmoRequest, readCosmoFile, readCosmoImage } from './AIChat';
import { cosmoBubbleImageSrc } from '../components/cosmo/CosmoMessageRow';

const base = { type: 'file', format: 'pdf', title: 'ملخص' } as const;
const liveLink = { url: 'https://example.supabase.co/object/sign/x', path: 'u1/x.pdf', expiresAt: new Date(Date.now() + 3_600_000).toISOString() };
const deadLink = { ...liveLink, expiresAt: new Date(Date.now() - 60_000).toISOString() };

describe('readCosmoFile restores what the card needs', () => {
  it('keeps the text of a small card', () => {
    const action = readCosmoFile({ ...base, content: '# الخلية' });
    expect(action?.content).toBe('# الخلية');
    expect(action?.contentOmitted).toBeUndefined();
  });

  it('marks a card whose text was too large to store', () => {
    const action = readCosmoFile({ ...base, content: 'x'.repeat(40_001), link: liveLink });
    expect(action?.content).toBeUndefined();
    expect(action?.contentOmitted).toBe(true);
    expect(action?.link?.url).toBe(liveLink.url);
  });

  it('keeps a card that says its text was omitted, even with no link to the stored copy', () => {
    const action = readCosmoFile({ ...base, contentOmitted: true });
    expect(action).toMatchObject({ type: 'file', format: 'pdf', title: 'ملخص', contentOmitted: true });
    expect(action?.link).toBeUndefined();
  });

  it('keeps an expired stored link on a card with no text, so the card can say the file is gone', () => {
    const action = readCosmoFile({ ...base, link: deadLink, contentOmitted: true });
    expect(action?.contentOmitted).toBe(true);
    expect(action?.link?.expiresAt).toBe(deadLink.expiresAt);
  });

  it('still drops a card with neither text, chart, link nor the omitted flag', () => {
    expect(readCosmoFile(base)).toBeUndefined();
  });
});

describe('readCosmoImage restores what the card needs', () => {
  const image = { type: 'image', jobId: 'job-1', keyIndex: 2, prompt: 'خلية', caption: 'الخلية' } as const;

  it('keeps a valid https link and url, like readCosmoFile keeps a file link', () => {
    const action = readCosmoImage({ ...image, link: liveLink, url: 'https://example.com/cell.png' });
    expect(action?.link).toEqual(liveLink);
    expect(action?.url).toBe('https://example.com/cell.png');
    expect(action).toMatchObject({ type: 'image', jobId: 'job-1', keyIndex: 2, caption: 'الخلية' });
  });

  it('drops a non-https or malformed link/url instead of rendering it', () => {
    const action = readCosmoImage({
      ...image,
      link: { url: 'http://example.com/cell.png', path: 'u1/cell.png', expiresAt: liveLink.expiresAt },
      url: 'javascript:alert(1)',
    });
    expect(action?.link).toBeUndefined();
    expect(action?.url).toBeUndefined();
    expect(readCosmoImage({ ...image, link: { url: 'https://example.com/cell.png' } })?.link).toBeUndefined();
  });

  it('still restores a job with no stored link yet, so the card can poll it', () => {
    expect(readCosmoImage(image)).toMatchObject({ type: 'image', jobId: 'job-1' });
    expect(readCosmoImage({ ...image, jobId: '' })).toBeUndefined();
  });
});

describe('sent user bubble image thumbnail (live 2026-12-31)', () => {
  it('wraps raw base64 attachment data as a data URL with its real mime type', () => {
    expect(cosmoUserImageSrc({ data: 'aGVsbG8=', mimeType: 'image/png', kind: 'image' }))
      .toBe('data:image/png;base64,aGVsbG8=');
    expect(cosmoUserImageSrc({ data: 'aGVsbG8=', mimeType: 'image/jpeg', kind: 'image' }))
      .toBe('data:image/jpeg;base64,aGVsbG8=');
    expect(cosmoUserImageSrc({ data: 'data:image/webp;base64,AAAA', mimeType: 'image/webp', kind: 'image' }))
      .toBe('data:image/webp;base64,AAAA');
    expect(cosmoUserImageSrc({ data: 'aGVsbG8=', mimeType: 'application/pdf', kind: 'file' })).toBeUndefined();
    expect(cosmoUserImageSrc(null)).toBeUndefined();
  });

  it('the bubble row never hands raw base64 to <img src>', () => {
    expect(cosmoBubbleImageSrc('aGVsbG8=')).toBe('data:image/png;base64,aGVsbG8=');
    expect(cosmoBubbleImageSrc('data:image/png;base64,AAAA')).toBe('data:image/png;base64,AAAA');
    expect(cosmoBubbleImageSrc('https://example.com/x.png')).toBe('https://example.com/x.png');
    expect(cosmoBubbleImageSrc(undefined)).toBeUndefined();
  });
});

describe('standalone requests do not re-send the stale attachment', () => {
  it('a named-topic PDF and an explicit web search stand alone', () => {
    expect(isStandaloneCosmoRequest('اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط')).toBe(true);
    expect(isStandaloneCosmoRequest('ابحث في الويب عن سعر الدولار النهارده وقولي المصدر')).toBe(true);
  });

  it('follow-ups about the attached file keep it', () => {
    expect(isStandaloneCosmoRequest('لخص الملف ده في PDF')).toBe(false);
    expect(isStandaloneCosmoRequest('اشرح الصورة دي')).toBe(false);
    expect(isStandaloneCosmoRequest('وإيه أهم نقطة فيه؟')).toBe(false);
  });
});
