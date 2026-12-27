import { describe, expect, it } from 'vitest';
import { stripEmoji } from './cosmoText';

describe('stripEmoji', () => {
  it('takes the rocket out of the sentence a member reads', () => {
    const said = 'بدأت توليد الاختبار من الملف المرفق دلوقتي، وهيظهر هنا أول ما يخلص. استنى لحظات 🚀';
    const cleaned = stripEmoji(said);
    expect(cleaned).toBe('بدأت توليد الاختبار من الملف المرفق دلوقتي، وهيظهر هنا أول ما يخلص. استنى لحظات');
    expect(cleaned).not.toMatch(/\u{1F680}/u);
  });

  it('leaves a sentence without emoji exactly as it was', () => {
    const said = 'الاختبار جاهز. افتحه من هنا.';
    expect(stripEmoji(said)).toBe(said);
  });

  it('cleans a symbol that sat before punctuation, and a doubled space it left behind', () => {
    expect(stripEmoji('تمام ✅ ، خلصنا')).toBe('تمام، خلصنا');
    expect(stripEmoji('خلصنا 🎉')).toBe('خلصنا');
  });

  it('keeps Arabic and Latin letters, digits and punctuation untouched', () => {
    const said = 'سؤال 1: أي مما يلي صحيح (أ) النمو (ب) التكاثر؟ Answer: A.';
    expect(stripEmoji(said)).toBe(said);
  });
});
