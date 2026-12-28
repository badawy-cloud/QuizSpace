import React from 'react';
import { X, Copy, Check, Sparkles, ClipboardPaste } from 'lucide-react';
import type { Question } from '../types';
import { fetchWithAuth } from '../lib/authFetch';
import { getApiUrl } from '../lib/origin';

/**
 * The way out when the site cannot read a paper.
 *
 * A photographed paper is the case the in-site reader is weakest at, and there is no reason to leave
 * the person stuck: they already have a capable model in another tab. This hands them the prompt, the
 * two places to paste the images, and a box to bring the answer back in the site's own marker format.
 *
 * The pasted text is parsed by the same parser the extractor uses, so nothing here is a second format
 * and nothing is invented on the way in.
 */
const PROMPT_TEXT = `حوّل الصفحات المرفقة إلى ملف PDF منظّم للأسئلة، بنفس الترتيب، وبدون اختراع أسئلة أو حذف سؤال موجود.
لكل سؤال:
- نص السؤال في سطر مستقل.
- خياراته الأربعة تحته، كل خيار في سطر.
- ثم الإجابة الصحيحة معلَّمة بوضوح تحت الخيارات، بالصيغة: الإجابة الصحيحة: ...
اكتب كل شيء بالعربية ومن اليمين إلى اليسار، بخط واضح، وبلا أي شرح أو تعليق أو مقدمة. أعد ملف PDF فقط.`;

const USER_LINE = 'أرفق صور صفحات الامتحان بالترتيب، ولو الملف صفحات كثيرة ابعتها على دفعات صغيرة من 3 إلى 5 صفحات. بعد ما تحصل على ملف PDF، نزّله وارجع هنا وارفعه، وسنقرأه ونحوّله إلى اختبار.';

interface ParsedRow {
  number?: number;
  text?: string;
  type?: string;
  options?: unknown;
  correctAnswer?: string;
  correctIndex?: number | null;
}

interface ParseResponse {
  questions?: ParsedRow[];
  count?: number;
  withAnswer?: number;
  withoutAnswer?: number;
  error?: string;
}

function toQuestion(row: ParsedRow, index: number): Question {
  const options = Array.isArray(row.options)
    ? row.options.map(option => (typeof option === 'string' ? option : String((option as { text?: unknown })?.text ?? ''))).filter(Boolean)
    : [];
  const type = row.type === 'tf' || row.type === 'essay' ? row.type : 'mcq';
  const correctIndex = typeof row.correctIndex === 'number' && row.correctIndex >= 0 ? row.correctIndex : 0;
  return {
    id: `pasted-${Date.now()}-${index}`,
    number: typeof row.number === 'number' ? row.number : index + 1,
    type,
    text: String(row.text ?? ''),
    options: type === 'tf' && options.length === 0 ? ['صح', 'خطأ'] : options,
    correctIndex,
    correctAnswer: row.correctAnswer ? String(row.correctAnswer) : '',
    // Nothing that arrives this way was read by the site, so every row asks for a look.
    reviewRequired: true,
  };
}

export function ScannedFileFallback({ isAr = true, onImport, variant = 'overlay' }: { isAr?: boolean; onImport?: (questions: Question[]) => void; variant?: 'overlay' | 'page' }) {
  // On its own route (/create/import) the tool is the page itself, not a
  // floating button opening a dialog over another method's page.
  const isPage = variant === 'page';
  const [open, setOpen] = React.useState(isPage);
  const [pasted, setPasted] = React.useState('');
  const [copied, setCopied] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  const [result, setResult] = React.useState<ParseResponse | null>(null);
  const [error, setError] = React.useState('');

  const copyPrompt = async () => {
    try {
      await navigator.clipboard.writeText(PROMPT_TEXT);
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch {
      setError(isAr ? 'تعذر النسخ. حدد النص وانسخه يدويًا.' : 'Could not copy. Select the text and copy it.');
    }
  };

  const parse = async () => {
    setBusy(true);
    setError('');
    setResult(null);
    try {
      const response = await fetchWithAuth(getApiUrl('/api/ai/parse-question-text'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ text: pasted }),
      });
      const payload = await response.json().catch(() => ({})) as ParseResponse;
      if (!response.ok) throw new Error(payload.error || (isAr ? 'تعذر قراءة النص الملصق.' : 'Could not read the pasted text.'));
      setResult(payload);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : String(caught));
    } finally {
      setBusy(false);
    }
  };

  const importRows = () => {
    const rows = result?.questions || [];
    if (!rows.length || !onImport) return;
    onImport(rows.map(toQuestion));
    if (!isPage) setOpen(false);
    setPasted('');
    setResult(null);
  };

  return (
    <>
      {!isPage && (
      <button
        type="button"
        onClick={() => setOpen(true)}
        className="fixed bottom-5 left-5 z-[9998] flex items-center gap-2 rounded-2xl border border-[#2AC3BB]/40 bg-[#07171d] px-4 py-3 text-xs font-black text-[#2AC3BB] shadow-[0_8px_30px_rgba(0,0,0,0.35)] transition hover:bg-[#0b2530]"
        dir="rtl"
      >
        <Sparkles className="h-4 w-4" />
        الملف صعب القراءة؟
      </button>
      )}

      {open && (
        <div className={isPage ? 'dark' : 'dark fixed inset-0 z-[10030] flex items-center justify-center overflow-y-auto bg-slate-950/85 p-3 backdrop-blur-xl sm:p-6'} dir="rtl">
          <div className={isPage ? 'flex w-full flex-col overflow-hidden rounded-3xl border border-[#2AC3BB]/35 bg-[#07171d] text-white shadow-[0_0_80px_rgba(0,116,114,0.35)] motion-safe:animate-fade-in' : 'my-auto flex max-h-[92dvh] w-full max-w-3xl flex-col overflow-hidden rounded-3xl border border-[#2AC3BB]/35 bg-[#07171d] text-white shadow-[0_0_80px_rgba(0,116,114,0.35)]'}>
            <div className="flex shrink-0 items-center justify-between gap-4 border-b border-white/10 px-5 py-4">
              <div>
                <h2 className="text-lg font-black text-white">حوّل الملف إلى PDF منظّم ثم ارفعه هنا</h2>
                <p className="mt-1 text-xs font-medium text-slate-300">انسخ الطلب، أرفق صور الصفحات في ChatGPT أو Gemini، ونزّل ملف PDF الذي يعطيه لك، ثم ارفعه هنا.</p>
              </div>
              {!isPage && <button type="button" onClick={() => setOpen(false)} aria-label="إغلاق" className="rounded-2xl border border-white/20 bg-white/5 p-2 text-white transition hover:bg-white/15"><X className="h-4 w-4" /></button>}
            </div>

            <div className="min-h-0 flex-1 space-y-4 overflow-y-auto p-5">
              <div>
                <div className="mb-2 flex items-center justify-between">
                  <span className="text-xs font-black text-slate-300">١. الطلب</span>
                  <button type="button" onClick={copyPrompt} className="flex items-center gap-1.5 rounded-xl border border-[#2AC3BB]/40 bg-[#2AC3BB]/15 px-3 py-1.5 text-xs font-black text-[#2AC3BB] transition hover:bg-[#2AC3BB]/25">
                    {copied ? <Check className="h-3.5 w-3.5" /> : <Copy className="h-3.5 w-3.5" />}
                    {copied ? 'تم النسخ' : 'نسخ الطلب'}
                  </button>
                </div>
                <pre className="max-h-56 overflow-y-auto whitespace-pre-wrap rounded-2xl border border-white/10 bg-black/30 p-4 text-[11px] leading-6 text-slate-200">{PROMPT_TEXT}</pre>
                <p className="mt-2 text-[11px] font-medium text-slate-400">{USER_LINE}</p>
              </div>

              <div className="flex flex-wrap gap-2">
                <a href="https://chat.openai.com/" target="_blank" rel="noreferrer" className="rounded-xl border border-white/20 bg-white/5 px-4 py-2 text-xs font-black text-white transition hover:bg-white/15">افتح ChatGPT</a>
                <a href="https://gemini.google.com/app" target="_blank" rel="noreferrer" className="rounded-xl border border-white/20 bg-white/5 px-4 py-2 text-xs font-black text-white transition hover:bg-white/15">افتح Gemini</a>
              </div>

              <div>
                <span className="mb-2 block text-xs font-black text-slate-300">بديل: لو أعطاك المساعد نصًا بدل ملف PDF، الصقه هنا</span>
                <textarea
                  value={pasted}
                  onChange={event => setPasted(event.target.value)}
                  dir="auto"
                  rows={8}
                  placeholder="* [mcq] نص السؤال&#10;+الخيار الأول&#10;+الخيار الثاني ="
                  className="w-full rounded-2xl border border-white/15 bg-black/30 p-4 text-xs leading-6 text-white outline-none focus:border-[#2AC3BB]/60"
                />
                <button
                  type="button"
                  disabled={busy || !pasted.trim()}
                  onClick={parse}
                  className="mt-2 flex items-center gap-2 rounded-xl border border-[#2AC3BB]/40 bg-[#2AC3BB]/20 px-4 py-2 text-xs font-black text-[#2AC3BB] transition hover:bg-[#2AC3BB]/30 disabled:opacity-40"
                >
                  <ClipboardPaste className="h-3.5 w-3.5" />
                  {busy ? 'جارٍ القراءة…' : 'اقرأ الأسئلة'}
                </button>
              </div>

              {error && <p className="rounded-xl border border-red-500/30 bg-red-500/10 p-3 text-xs font-bold text-red-300">{error}</p>}

              {result && (
                <div className="rounded-2xl border border-white/15 bg-white/[0.05] p-4">
                  <p className="text-sm font-black text-white">
                    وجدنا {result.count ?? 0} سؤالًا، منها {result.withAnswer ?? 0} بإجابة و{result.withoutAnswer ?? 0} بدون إجابة.
                  </p>
                  <p className="mt-1 text-[11px] font-medium text-slate-400">كل سؤال من هذه الطريقة يحتاج مراجعة منك قبل النشر.</p>
                  <button
                    type="button"
                    onClick={importRows}
                    disabled={!result.count || !onImport}
                    className="mt-3 rounded-xl bg-[#2AC3BB] px-4 py-2 text-xs font-black text-[#04202a] transition hover:brightness-110 disabled:opacity-40"
                  >
                    أضف الأسئلة إلى المحرر
                  </button>
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </>
  );
}

export default ScannedFileFallback;
