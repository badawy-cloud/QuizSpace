import { describe, expect, it } from 'vitest';
import { PDF_TEXT_LAYER_REJECTED, parsePdfTextLayerRejection, pdfTextLayerRejectionNotice } from './pdfTextLayerRejection';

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
