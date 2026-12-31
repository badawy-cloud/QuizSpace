import { readFileSync as readFileSyncUntyped } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  cosmoAttachmentBytesMissing,
  cosmoAttachmentList,
  cosmoPreparedHasAttachmentText,
  effectiveAttachmentMime,
  prepareCosmoUserContent,
} from './routes/aiRoutes';
import { composeGatewayMessage } from './cosmoGateway';

const fixturesDir = decodeURIComponent(import.meta.url.replace(/^file:\/\//, '').replace(/\/[^/]+$/, ''));
const readFileSync = readFileSyncUntyped as unknown as (path: string) => Buffer;
const fixtureBase64 = (name: string) =>
  (readFileSync(`${fixturesDir}/fixtures/${name}`) as unknown as { toString(encoding: string): string }).toString('base64');

describe('Cosmo attachment mime normalisation', () => {
  it('recognises Office files a picker labelled octet-stream', () => {
    expect(effectiveAttachmentMime('lecture.docx', 'application/octet-stream'))
      .toBe('application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    expect(effectiveAttachmentMime('sheet.xlsx', ''))
      .toBe('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    expect(effectiveAttachmentMime('notes.txt', 'binary/octet-stream')).toBe('text/plain');
    expect(effectiveAttachmentMime('photo.png', 'image/png')).toBe('image/png');
  });

  it('extracts a docx sent as octet-stream into the prepared turn', async () => {
    const body = {
      prompt: 'اشرح الملف ده باختصار في 3 نقط',
      attachment: { data: fixtureBase64('sample.docx'), mimeType: 'application/octet-stream', name: 'sample.docx' },
    };
    expect(cosmoAttachmentList(body)[0].mimeType).toContain('wordprocessingml');
    const prepared = await prepareCosmoUserContent(body, {} as any, 'user-1');
    expect(cosmoPreparedHasAttachmentText(prepared)).toBe(true);
    expect(String(prepared)).toContain('SOURCE DOCUMENT');
  });

  it('flags an attachment whose bytes never arrived', () => {
    expect(cosmoAttachmentBytesMissing({ attachment: { name: 'a.docx', mimeType: '', data: '' } })).toBe(true);
    expect(cosmoAttachmentBytesMissing({ attachment: { name: 'a.docx', mimeType: '', data: 'AA==' } })).toBe(false);
    expect(cosmoAttachmentBytesMissing({ prompt: 'hi' })).toBe(false);
  });

  it('puts the current turn and its file text before conversation history', () => {
    const composed = composeGatewayMessage(
      'اشرح الملف\n\nSOURCE DOCUMENT\nFile: lecture.docx\nنص الملف هنا',
      [{ role: 'user', content: 'سؤال قديم' }, { role: 'assistant', content: 'رد قديم' }],
    );
    expect(composed.indexOf('نص الملف هنا')).toBeGreaterThan(-1);
    expect(composed.indexOf('نص الملف هنا')).toBeLessThan(composed.indexOf('سياق المحادثة:\n'));
  });
});
