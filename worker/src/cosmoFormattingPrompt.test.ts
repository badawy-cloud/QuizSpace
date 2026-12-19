import { describe, expect, it } from 'vitest';
import { buildCosmoSystemInstruction } from './routes/aiRoutes';

const prompt = () => buildCosmoSystemInstruction('', 'الباقة: Diamond', { currentPage: '/dashboard/aichat', siteStatus: 'متاح' });

describe('Cosmo reply formatting contract', () => {
  it('asks for a table when comparing, with a separator row and no HTML', () => {
    const text = prompt();
    expect(text).toContain('جدول ماركداون');
    expect(text).toContain('|---|---|');
    expect(text).toContain('بدون HTML');
  });

  it('requires one coloured highlight in an answer that has a key term', () => {
    const text = prompt();
    expect(text).toContain('الإبراز الملوّن إلزامي');
    expect(text).toContain('==كده==');
    expect(text).toContain('ممنوع تسيب إجابة فيها مصطلح أساسي من غير إبراز');
  });

  it('asks for full markdown links that are never truncated', () => {
    const text = prompt();
    expect(text).toContain('[نص الرابط](الرابط الكامل)');
    expect(text).toContain('من غير قصّ الرابط');
  });

  it('warns against leaving a marker open and against breaking a table row', () => {
    const text = prompt();
    expect(text).toContain('اقفل == اللي بتفتحه');
    expect(text).toContain('متستخدمهاش جوه جدول');
  });
});
