import { describe, expect, it } from 'vitest';
import { describeAiFailure } from './aiLogger';

describe('describeAiFailure', () => {
  it('says the licence is missing when Workers AI answers 5016', () => {
    const message = describeAiFailure(new Error("5016: Prior to using this model, you must submit the prompt 'agree'. By submitting 'agree' you agree to the llama-3.2-11b-vision-instruct Community License."));
    expect(message).toContain('Licence is missing');
    expect(message).toContain('5016');
  });

  it('leaves an ordinary provider refusal alone', () => {
    expect(describeAiFailure(new Error('xkiro cohere/command-a-plus failed (429)'))).toBe('xkiro cohere/command-a-plus failed (429)');
  });

  it('still redacts a token', () => {
    expect(describeAiFailure(new Error('bad request with Bearer sk-abc123'))).toContain('[redacted]');
  });
});
