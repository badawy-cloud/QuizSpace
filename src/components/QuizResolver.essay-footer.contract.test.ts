import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/components/QuizResolver.tsx'), 'utf8');

describe('essay footer', () => {
  it('does not tell a student to pick an answer on an essay', () => {
    const essayBranch = source.indexOf("currentQuestion.type === 'essay' ? (");
    const chooseLine = source.indexOf('اختر إجابة للمتابعة');
    expect(essayBranch).toBeGreaterThan(0);
    expect(chooseLine).toBeGreaterThan(essayBranch);
  });

  it('names the button they have to press, in both grading modes', () => {
    expect(source).toContain('«تأكيد وحفظ الإجابة المقالية» عشان تكمّل');
    expect(source).toContain('«إرسال الإجابة وتصحيحها» عشان تكمّل');
  });

  it('shows the way forward instead of hiding it', () => {
    expect(source).toContain('bg-[#EE8361]/40 px-6 py-3 text-sm font-black text-[#14100c]/60');
  });
});
