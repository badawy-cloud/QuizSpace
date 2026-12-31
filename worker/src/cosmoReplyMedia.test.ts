import { describe, expect, it } from 'vitest';
import {
  AUDIO_REPLY_INSTRUCTION,
  enrichReplyWithAudio,
  normalizeReplyMediaLinks,
  noteMissingPdf,
  speakableText,
  stripVoiceInabilityClaim,
  wantsAudioReply,
  wantsPdfReply,
} from './cosmoReplyMedia';
import type { Env } from './platform';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'svc' } as unknown as Env;

describe('Cosmo reply media', () => {
  it('detects voice and PDF reply requests', () => {
    expect(wantsAudioReply('اشرح الخلية ورد صوتي')).toBe(true);
    expect(wantsAudioReply('اسمع الشرح')).toBe(true);
    expect(wantsAudioReply('اشرح الخلية')).toBe(false);
    expect(wantsPdfReply('اعمل الشرح PDF')).toBe(true);
    expect(wantsPdfReply('اشرح ملف الـPDF ده')).toBe(false);
  });

  it('detects Egyptian send/request forms for a voice reply', () => {
    for (const prompt of [
      'ابعتلي الصوت',
      'ابعت صوت',
      'عايز صوت',
      'ابعتلي صوت الشرح',
      'رد عليا بصوت',
      'ابعت الرد صوت',
      'send voice',
      'send me audio',
      // Close variants of the same request.
      'إبعتلي صوت الشرح ده',
      'عاوز صوت الشرح',
      'عايز الرد صوت',
      'ابعت الشرح صوت',
      'ابعتلي ملف الصوت',
      'كلمني بصوت',
      'send me a voice note',
      'please send the audio reply',
    ]) {
      expect(wantsAudioReply(prompt), prompt).toBe(true);
    }
  });

  it('does not treat a file request or talking about a sound as a voice-reply request', () => {
    for (const prompt of [
      'ابعت الملف',
      'ابعتلي الملف ده',
      'اشرح صوت القلب',
      'إيه سبب صوت الصفير',
      'عايز صوت القلب في السماعة',
      'الصوت بيطلع منين في الحنجرة؟',
      'send the file',
      'explain the heart sound',
    ]) {
      expect(wantsAudioReply(prompt), prompt).toBe(false);
    }
  });

  it('hides bare audio/PDF links behind player/card labels and keeps labelled links', () => {
    const out = normalizeReplyMediaLinks(
      'اسمع https://w.example/a.mp3?t=1 وملف https://w.example/b.pdf?t=2 و[جاهز](https://w.example/c.pdf) ورابط https://w.example/page',
    );
    expect(out).toContain('[اسمع الشرح](https://w.example/a.mp3?t=1)');
    expect(out).toContain('[ملف PDF](https://w.example/b.pdf?t=2)');
    expect(out).toContain('[جاهز](https://w.example/c.pdf)');
    expect(out).toContain('https://w.example/page');
  });

  it('speaks the reply via TTS and appends a hidden player link', async () => {
    const out = await enrichReplyWithAudio(env, {
      userId: 'u1', text: 'الخلية وحدة البناء.', origin: 'https://worker.example',
    }, {
      synthesize: async () => ({ bytes: new ArrayBuffer(4), contentType: 'audio/wav' }),
      storeFile: async () => 'deferred/u1/v.b64.wav',
      now: 1_700_000_000_000,
    });
    expect(out).toContain('[اسمع الشرح](https://worker.example/api/ai/file/deferred/u1/v.b64.wav?t=');
    expect(out).not.toMatch(/(^|\s)https:\/\/worker\.example/);
  });

  it('says plainly when TTS fails instead of promising audio', async () => {
    const out = await enrichReplyWithAudio(env, {
      userId: 'u1', text: 'الشرح كامل.', origin: 'https://worker.example',
    }, { synthesize: async () => null });
    expect(out).toContain('مقدرتش أعمل نسخة صوتية');
    expect(out).toContain('الشرح كامل.');
  });

  it('strips a voice-inability claim clause and keeps the rest of the reply', () => {
    // The live contradiction: this exact shape shipped above a working player.
    expect(stripVoiceInabilityClaim('مش قادر أرفق صوت في الرد ده، بس أهلاً بيك، الخلية وحدة البناء.'))
      .toBe('أهلاً بيك، الخلية وحدة البناء.');
    expect(stripVoiceInabilityClaim('للأسف مش هقدر أبعت رد صوتي. الشرح: الخلية وحدة البناء.'))
      .toBe('الشرح: الخلية وحدة البناء.');
    expect(stripVoiceInabilityClaim("I can't attach audio here, but here is the explanation."))
      .toBe('here is the explanation.');
    // Subject matter about a voice is not a claim about the reply.
    expect(stripVoiceInabilityClaim('المريض مش قادر يطلع صوت بسبب التهاب الحنجرة.'))
      .toBe('المريض مش قادر يطلع صوت بسبب التهاب الحنجرة.');
    expect(stripVoiceInabilityClaim('الخلية وحدة البناء.')).toBe('الخلية وحدة البناء.');
  });

  it('never prints or speaks the inability claim when audio enrichment succeeds', async () => {
    let spoken = '';
    const out = await enrichReplyWithAudio(env, {
      userId: 'u1',
      text: 'مش قادر أرفق صوت في الرد ده، بس أهلاً بيك، الخلية وحدة البناء.',
      origin: 'https://worker.example',
    }, {
      synthesize: async (text: string) => { spoken = text; return { bytes: new ArrayBuffer(4), contentType: 'audio/wav' }; },
      storeFile: async () => 'deferred/u1/v.b64.wav',
      now: 1_700_000_000_000,
    });
    expect(out).not.toContain('مش قادر أرفق');
    expect(out).toContain('أهلاً بيك، الخلية وحدة البناء.');
    expect(out).toContain('[اسمع الشرح](');
    expect(spoken).not.toContain('مش قادر');
    expect(spoken).toContain('الخلية وحدة البناء');
  });

  it('strips the claim when the agent attached its own audio link', async () => {
    const out = await enrichReplyWithAudio(env, {
      userId: 'u1',
      text: 'مش قادر أرفق صوت هنا. اسمع https://w.example/a.mp3',
      origin: 'https://worker.example',
    }, { synthesize: async () => { throw new Error('must not synthesize'); } });
    expect(out).not.toContain('مش قادر أرفق');
    expect(out).toContain('[اسمع الشرح](https://w.example/a.mp3)');
  });

  it('keeps the honest failure sentence when TTS fails, claim or not', async () => {
    const out = await enrichReplyWithAudio(env, {
      userId: 'u1',
      text: 'مش قادر أرفق صوت في الرد ده، بس الخلية وحدة البناء.',
      origin: 'https://worker.example',
    }, { synthesize: async () => null });
    expect(out).toContain('مقدرتش أعمل نسخة صوتية من الشرح المرة دي');
    expect(out).toContain('الخلية وحدة البناء.');
    expect(out).not.toContain('[اسمع الشرح]');
  });

  it('tells the agent the platform attaches the voice, so it never claims it cannot', () => {
    expect(AUDIO_REPLY_INSTRUCTION).toContain('مش قادر ترفق');
    expect(AUDIO_REPLY_INSTRUCTION).toContain('تلقائيًا');
  });

  it('notes a missing PDF honestly and strips links from speakable text', () => {
    expect(noteMissingPdf('الشرح كامل.')).toContain('ملف الـPDF ما اتجهزش');
    expect(noteMissingPdf('[ملف PDF](https://w.example/a.pdf)')).not.toContain('ما اتجهزش');
    expect(speakableText('**الخلية** [اسمع](https://w.example/a.mp3) وحدة')).toBe('الخلية وحدة');
  });
});
