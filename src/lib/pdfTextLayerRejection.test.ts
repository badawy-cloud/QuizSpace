import { describe, expect, it } from 'vitest';
import { PDF_TEXT_LAYER_REJECTED, parsePdfTextLayerRejection, pdfTextLayerRejectionNotice, isUnreadableArabicLayer, readsReversedArabic } from './pdfTextLayerRejection';

describe('the worker telling this side a PDF layer cannot be read', () => {
  it('reads the rejection out of a job error message', () => {
    const rejection = parsePdfTextLayerRejection(`${PDF_TEXT_LAYER_REJECTED}|pdf-text-fallback|25889`);
    expect(rejection).toEqual({ reader: 'pdf-text-fallback', chars: 25889 });
  });

  it('reads the structured rejection and shows the sentence the worker sent', () => {
    const error = JSON.stringify({
      code: PDF_TEXT_LAYER_REJECTED,
      reader: 'pdfjs',
      chars: 13890,
      message: {
        ar: 'طبقة النص داخل الملف مش مقروءة (13890 حرفًا)، فقرأنا صفحاته كصور بدلًا منها.',
        en: "The file's own text layer could not be read (13890 characters), so its pages were read as images instead.",
      },
    });
    const rejection = parsePdfTextLayerRejection(error);
    expect(rejection?.reader).toBe('pdfjs');
    expect(rejection?.chars).toBe(13890);
    expect(pdfTextLayerRejectionNotice(rejection!)).toContain('13890');
    expect(pdfTextLayerRejectionNotice(rejection!)).toContain('صور');
  });

  it('leaves another job error that happens to be JSON alone', () => {
    expect(parsePdfTextLayerRejection(JSON.stringify({ code: 'SOMETHING_ELSE', chars: 3 }))).toBeNull();
    expect(parsePdfTextLayerRejection('{"broken":')).toBeNull();
  });

  it('leaves every other failure alone', () => {
    expect(parsePdfTextLayerRejection('تعذر إكمال استخراج الأسئلة من الملف.')).toBeNull();
    expect(parsePdfTextLayerRejection('')).toBeNull();
    expect(parsePdfTextLayerRejection(null)).toBeNull();
  });

  it('says how much text was rejected, in words a reader can act on', () => {
    const notice = pdfTextLayerRejectionNotice({ reader: 'pdfjs', chars: 26362 });
    expect(notice).toContain('26362');
    expect(notice).toContain('صور');
  });
});

describe('a page whose own layer is noise', () => {
  it('flags the glyph soup a broken font map produces', () => {
    const scrambled = `صدر الإعلان العالمي لحقوق الإنسان في عام ${'×Υˆ'.repeat(20)}`;
    expect(isUnreadableArabicLayer(scrambled)).toBe(true);
  });

  it('keeps a page that really is Arabic', () => {
    expect(isUnreadableArabicLayer('صدر الإعلان العالمي لحقوق الإنسان في عام 1948')).toBe(false);
  });

  it('says nothing about a page that carries no Arabic at all', () => {
    expect(isUnreadableArabicLayer('Veterinary Economics - 80 MCQs')).toBe(false);
    expect(isUnreadableArabicLayer('')).toBe(false);
  });

  it('leaves an English page alone when its heading is Arabic', () => {
    const englishPaper = `بنك أسئلة\nVeterinary Economics - 80 MCQs\n1. Which of the following is a ruminant?\na) Horse b) Cow c) Dog d) Cat`;
    expect(isUnreadableArabicLayer(englishPaper)).toBe(false);
  });

  it('still judges an Arabic page that carries English terms', () => {
    const arabicPaper = `سؤال ١: أي مما يلي يعتبر من حقوق الإنسان الأساسية؟ أ) التعليم ب) الصحة ج) العمل د) كل ما سبق ${'×Υˆ'.repeat(20)}`;
    expect(isUnreadableArabicLayer(arabicPaper)).toBe(true);
  });
});

describe('a page whose own layer reads backwards', () => {
  it('flags a page stored in visual order', () => {
    const page = ['1 :ماع يف ناسنإلا قوقحل يملاعلا نالعإلا ردص', 'ددعتم نم رايتخالا ةلئسأ كنب'].join('\n');
    expect(readsReversedArabic(page)).toBe(true);
  });

  it('keeps a page in reading order', () => {
    const page = ['صدر الإعلان العالمي لحقوق الإنسان في عام 1948', 'بنك أسئلة الاختيار من متعدد'].join('\n');
    expect(readsReversedArabic(page)).toBe(false);
  });

  it('does not draw a page for one line that reads oddly', () => {
    const page = ['صدر الإعلان العالمي لحقوق الإنسان في عام 1948', 'ددعتم نم رايتخالا ةلئسأ كنب'].join('\n');
    expect(readsReversedArabic(page)).toBe(false);
  });

  it('says nothing about a page with no Arabic in it', () => {
    expect(readsReversedArabic('Veterinary Economics - 80 MCQs\n1. Which of these is a ruminant?')).toBe(false);
    expect(readsReversedArabic('')).toBe(false);
  });
});
