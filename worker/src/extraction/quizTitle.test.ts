import { describe, expect, it } from 'vitest';
import { chooseQuizTitle, deriveQuizTitle, isGenericQuizTitle, titleIsSupportedBySource } from './schemas';

describe('deriveQuizTitle', () => {
  it('does not name the quiz after a fragment at the top of the file', () => {
    const text = [
      'فيزياء طولية',
      '',
      'تقاس الكتلة بالكيلوجرام في النظام الدولي.',
      'تقاس السرعة بالمتر لكل ثانية، والسرعة كمية متجهة.',
      'يبلغ طول الجسم مقدارًا ثابتًا، وطول الجسم لا يتغير بسرعة الحركة.',
      'درجة الحرارة تقاس بالكلفن، والحرارة تنتقل من الجسم الأسخن إلى الأبرد.',
    ].join('\n');
    const title = deriveQuizTitle('large-synthetic-ar.docx', text);
    expect(title).not.toBe('فيزياء طولية');
    expect(title).toBe('اختبار من محتوى الملف');
  });

  it('takes a heading whose words run through the whole document', () => {
    const text = [
      'الدرس الثالث: السد العالي وبحيرة ناصر',
      '',
      'يقع السد العالي جنوب أسوان. وتبلغ السعة القصوى لبحيرة ناصر نحو 169 مليار متر مكعب.',
      'أنشئت بحيرة ناصر خلف السد العالي، ويمتد جزء من بحيرة ناصر إلى السودان.',
      'للسد العالي وظيفتان، ولبحيرة ناصر دور في تنظيم المياه بين المواسم.',
    ].join('\n');
    expect(deriveQuizTitle('lesson.pdf', text)).toBe('الدرس الثالث: السد العالي وبحيرة ناصر');
  });

  it('falls back to what the quiz covers when nothing repeats, and names the file', () => {
    const text = 'تعريف أول لا يتكرر.\nتعريف ثانٍ مختلف تمامًا عن الأول.\nتعريف ثالث لا يشبه ما قبله.';
    expect(deriveQuizTitle('محاضرة الأحياء.docx', text)).toBe('اختبار من محتوى الملف');
  });

  it('treats the coverage title as generic so a better one can still replace it', () => {
    expect(isGenericQuizTitle('اختبار من محتوى الملف')).toBe(true);
    expect(isGenericQuizTitle('الدرس الثالث: السد العالي')).toBe(false);
  });

  it('ignores a line of shouted capitals as a title', () => {
    const text = [
      'VETERINARY ECONOMICS — SOLVED MCQ BANK',
      '',
      'Veterinary Economics is the study of the economics of animal production.',
      'Animal production and veterinary economics meet in farm management.',
      'The economics of veterinary practice decide what a practice can buy.',
    ].join('\n');
    expect(deriveQuizTitle('bank.pdf', text)).toBe('اختبار من محتوى الملف');
  });
});

describe('chooseQuizTitle', () => {
  const facts = Array.from({ length: 20 }, (_, index) =>
    `الحقيقة رقم ${index + 1}: عاصمة الدولة هي المدينة التي يقع فيها مقر الحكم، وهي معلومة أساسية في الدرس.`).join('\n');

  it('rejects a model title that shares almost nothing with the document', () => {
    expect(titleIsSupportedBySource('فيزياء طولية', facts)).toBe(false);
    expect(chooseQuizTitle('فيزياء طولية', 'large.docx', facts)).toBe('اختبار من محتوى الملف');
  });

  it('keeps a model title whose words run through the document', () => {
    const title = 'عاصمة الدولة ومقر الحكم';
    expect(titleIsSupportedBySource(title, facts)).toBe(true);
    expect(chooseQuizTitle(title, 'large.docx', facts)).toBe(title);
  });

  it('derives one when the model sends nothing', () => {
    expect(chooseQuizTitle('', 'bank.pdf', facts)).toBe('اختبار من محتوى الملف');
    expect(chooseQuizTitle('اختبار مستخرج من الملف', 'bank.pdf', facts)).toBe('اختبار من محتوى الملف');
  });
});
