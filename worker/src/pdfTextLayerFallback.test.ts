import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { pdfTextLayerRejectedMessage, PDF_TEXT_LAYER_REJECTED } from './documentExtraction';

/**
 * A rejected text layer is not a dead end. The browser used to draw the pages and the phone could not,
 * so the same file was a quiz on one client and an error on the other. The rejection now falls into the
 * vision read inside the worker, which is the only side that can send a page to a model.
 */
describe('a PDF whose own text layer cannot be read', () => {
  const pipeline = readFileSync('worker/src/extraction/aiPipeline.ts', 'utf8');

  it('falls into the vision read instead of throwing', () => {
    expect(pipeline).not.toContain('if (layer.rejected) throw');
    expect(pipeline).toContain('if (layer.rejected) {');
    const branch = pipeline.slice(pipeline.indexOf('if (layer.rejected) {'), pipeline.indexOf('text = layer.text;'));
    expect(branch).toContain('await extractPdfVision(source, job, env, onProgress)');
    // The member is told, in the quiz's own description, that the pages were read as images.
    expect(branch).toContain('pdfTextLayerRejectedMessage(layer.chars).ar');
  });

  it('keeps the token for the log and the words for the member', () => {
    const messages = pdfTextLayerRejectedMessage(13890);
    expect(messages.ar).toContain('13890');
    expect(messages.ar).toContain('صور');
    expect(messages.en).toContain('13890');
    expect(messages.en.toLowerCase()).toContain('images');
    expect(PDF_TEXT_LAYER_REJECTED).toBe('PDF_TEXT_LAYER_REJECTED');
  });
});
