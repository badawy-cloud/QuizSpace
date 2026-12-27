import { describe, expect, it } from 'vitest';
import { TRANSCRIBE_INSTRUCTION, transcribeAudio, transcribeWithGemini } from './audioTranscribe';

const audio = { bytes: new ArrayBuffer(8), type: 'audio/mpeg', filename: 'note.mp3' };

describe('a voice note as words', () => {
  it('reads with Gemini first, in the recording language, without translating', async () => {
    const result = await transcribeAudio(audio, {
      gemini: async () => 'السلام عليكم، عندي سؤال',
      workersAi: async () => 'second reader',
    });
    expect(result.provider).toBe('gemini');
    expect(result.text).toContain('السلام');
    expect(TRANSCRIBE_INSTRUCTION).toContain('من غير ترجمة');
    expect(TRANSCRIBE_INSTRUCTION).toContain('[غير واضح]');
  });

  it('falls to Workers AI when Gemini fails, and to the paid reader after that', async () => {
    const viaWorkers = await transcribeAudio(audio, {
      gemini: async () => { throw new Error('gemini down'); },
      workersAi: async () => 'من العامل',
    });
    expect(viaWorkers.provider).toBe('workers-ai');
    const viaWhisper = await transcribeAudio(audio, {
      gemini: async () => '',
      workersAi: async () => { throw new Error('no binding'); },
      whisper: async () => 'من المدفوع',
    });
    expect(viaWhisper.provider).toBe('whisper');
  });

  it('says plainly when nothing could read it', async () => {
    const result = await transcribeAudio(audio, { gemini: async () => '', workersAi: async () => '' });
    expect(result.provider).toBe('none');
    expect(result.text).toBe('');
  });

  it('sends the recording inline with the instruction', async () => {
    let sent: unknown[] = [];
    const text = await transcribeWithGemini({ GEMINI_API_KEY: 'k' }, audio, async content => {
      sent = content;
      return 'نص';
    });
    expect(text).toBe('نص');
    expect(String((sent[0] as { file?: { file_data?: string } }).file?.file_data)).toContain('data:audio/mpeg;base64,');
    expect((sent[1] as { text?: string }).text).toBe(TRANSCRIBE_INSTRUCTION);
  });
});
