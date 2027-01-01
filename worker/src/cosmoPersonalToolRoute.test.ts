import { describe, expect, it, vi, afterEach } from 'vitest';
import { buildPersonalToolJobPrompt, classifyPersonalToolTurn } from './cosmoPersonalToolRoute';
import { runCosmoToolTurn } from './cosmoToolTurn';
import { deliverFileViaTool } from './cosmoTools';
import { PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR } from './personalFileGate';
import { deferredInstantText, readDeferredState } from './cosmoDeferred';

const docx = { name: 'lecture.docx', mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' };
const pdf = { name: 'lecture.pdf', mimeType: 'application/pdf' };
const png = { name: 'cover.png', mimeType: 'image/png' };
const personal = { PERSONAL_MUSE_GATEWAY_MODE: '1' } as any;

afterEach(() => { vi.unstubAllGlobals(); });

describe('personal-Muse tool routing: member files never reach an external tool model', () => {
  it('routes edit / PDF page work / file-from-file / image-from-file to the gateway job', () => {
    expect(classifyPersonalToolTurn({ prompt: 'عدّل الملف ده وغيّر العنوان', attachment: docx }).route).toBe('gateway');
    expect(classifyPersonalToolTurn({ prompt: 'استخرج الصفحات 2-5 من الملف ده', attachment: pdf }).route).toBe('gateway');
    expect(classifyPersonalToolTurn({ prompt: 'اعمل ملف PDF فيه ملخص الملف ده', attachment: pdf }).route).toBe('gateway');
    expect(classifyPersonalToolTurn({ prompt: 'اعمل صورة تلخص الملف ده', attachment: pdf }).route).toBe('gateway');
    expect(classifyPersonalToolTurn({ prompt: 'لخص الملف ده', attachment: pdf }).route).toBe('gateway');
    expect(classifyPersonalToolTurn({ prompt: 'اشرح الصورة دي', attachment: png }).route).toBe('gateway');
  });

  it('keeps the deterministic no-model tools direct: quiz handoff, convert, question pages', () => {
    expect(classifyPersonalToolTurn({ prompt: 'اعمل اختبار 20 سؤال من الملف ده', attachment: pdf }).route).toBe('quiz');
    expect(classifyPersonalToolTurn({ prompt: 'حوّل الملف ده PDF', attachment: docx }).route).toBe('convert');
    expect(classifyPersonalToolTurn({ prompt: 'حط الأسئلة اللي في الملف ده في صور مصممة واجمعها PDF', attachment: pdf }).route).toBe('question-pages');
  });

  it('preserves non-file tool features with a stale attachment, file text stripped by the caller', () => {
    expect(classifyPersonalToolTurn({ prompt: 'اعمل صورة لقلب بقرة', attachment: png }).route).toBe('non-file-tool');
    expect(classifyPersonalToolTurn({ prompt: 'ابحث في الويب عن سعر الدولار النهارده', attachment: pdf }).route).toBe('non-file-tool');
    expect(classifyPersonalToolTurn({ prompt: 'اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط', attachment: png }).route).toBe('non-file-tool');
    expect(classifyPersonalToolTurn({ prompt: 'اعمل اختبار عن التهاب الضرع', attachment: pdf }).route).toBe('non-file-tool');
  });

  it('stored file text: from-file work goes to the gateway, original-only work asks for re-upload, topic tools are sanitised', () => {
    expect(classifyPersonalToolTurn({ prompt: 'اعمل ملف PDF من الملف اللي بعته', hasStoredFileText: true }).route).toBe('gateway');
    expect(classifyPersonalToolTurn({ prompt: 'اعمل اختبار من الملف اللي بعته', hasStoredFileText: true }).route).toBe('reupload');
    expect(classifyPersonalToolTurn({ prompt: 'عدّل الملف اللي بعته', hasStoredFileText: true }).route).toBe('reupload');
    expect(classifyPersonalToolTurn({ prompt: 'ابحث في الويب عن سعر الدولار', hasStoredFileText: true }).route).toBe('non-file-tool');
    expect(classifyPersonalToolTurn({ prompt: 'إيه أهم نقطة في الملف؟', hasStoredFileText: true }).route).toBe('pass');
    expect(classifyPersonalToolTurn({ prompt: 'ازيك يا كوزمو' }).route).toBe('pass');
  });

  it('marks file/image production so the daily caps are checked before the job starts', () => {
    const edit = classifyPersonalToolTurn({ prompt: 'عدّل الملف ده', attachment: docx });
    expect(edit.producesFile).toBe(true);
    expect(edit.kind).toBe('tool');
    const image = classifyPersonalToolTurn({ prompt: 'اعمل صورة من الملف ده', attachment: pdf });
    expect(image.wantsImage).toBe(true);
    const explain = classifyPersonalToolTurn({ prompt: 'اشرح الملف ده', attachment: pdf });
    expect(explain.kind).toBe('file');
    expect(explain.producesFile).toBe(false);
  });

  it('the gateway job carries the file link and the upload-door return, and forbids external providers', () => {
    const job = buildPersonalToolJobPrompt({
      prompt: 'عدّل العنوان في الملف ده',
      files: [{ name: 'lecture.docx', link: 'https://quiz-space-ai.example/api/ai/file/deferred/u1/abc.docx?t=1&s=x', textExcerpt: 'نص المحاضرة' }],
    });
    expect(job).toContain('عدّل العنوان في الملف ده');
    expect(job).toContain('https://quiz-space-ai.example/api/ai/file/deferred/u1/abc.docx?t=1&s=x');
    expect(job).toContain('POST /v1/assistant/upload');
    expect(job).toContain('ممنوع تبعت محتوى الملف لأي خدمة أو نموذج خارجي');
    expect(job).toContain('ممنوع تقول إن الملف جاهز من غير الرابط');
  });

  it('the tool loop itself refuses a member file in personal mode without any provider call', async () => {
    const fetchMock = vi.fn(async () => { throw new Error('provider must not be called'); });
    vi.stubGlobal('fetch', fetchMock);
    const turn = await runCosmoToolTurn({
      env: personal,
      request: new Request('https://example.com/api/ai/chat'),
      userId: 'u1',
      isGuest: false,
      messages: [{ role: 'user', content: 'عدّل الملف ده\nSOURCE DOCUMENT\nmember file text' }],
      prompt: 'عدّل الملف ده',
      attachment: { data: 'aGVsbG8=', mimeType: docx.mimeType, name: docx.name },
    } as any);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(turn.text).toBe(PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR);
    expect(turn.toolErrored).toBe(true);
  });

  it('file delivery from a member file never enters the provider round in personal mode', async () => {
    const fetchMock = vi.fn(async () => { throw new Error('provider must not be called'); });
    vi.stubGlobal('fetch', fetchMock);
    const delivered = await deliverFileViaTool(
      personal,
      [{ role: 'user', content: 'اعمل PDF من الملف ده\nSOURCE DOCUMENT\nmember file text' }],
      '',
      {
        env: personal,
        request: new Request('https://example.com/api/ai/chat'),
        userId: 'u1',
        isGuest: false,
        prompt: 'اعمل PDF من الملف ده',
        attachment: { data: 'aGVsbG8=', mimeType: pdf.mimeType, name: pdf.name },
      } as any,
      {},
    );
    expect(delivered).toBeNull();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('a tool deferred job speaks about the result, not an explanation, and round-trips its kind', () => {
    expect(deferredInstantText('tool')).toContain('النتيجة هتوصلك');
    const state = readDeferredState({
      metadata: { deferred: { status: 'pending', kind: 'tool', gatewayId: 'g1', createdAt: new Date().toISOString() } },
    } as any);
    expect(state?.kind).toBe('tool');
  });
});
