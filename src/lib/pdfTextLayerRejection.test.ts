import { describe, expect, it } from 'vitest';
import { PDF_TEXT_LAYER_REJECTED, parsePdfTextLayerRejection, pdfTextLayerRejectionNotice, isUnreadableArabicLayer } from './pdfTextLayerRejection';

describe('the worker telling this side a PDF layer cannot be read', () => {
  it('reads the rejection out of a job error message', () => {
    const rejection = parsePdfTextLayerRejection(`${PDF_TEXT_LAYER_REJECTED}|pdf-text-fallback|25889`);
    expect(rejection).toEqual({ reader: 'pdf-text-fallback', chars: 25889 });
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
