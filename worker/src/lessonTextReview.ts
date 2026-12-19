/**
 * A cheap second pass over the words of a generated lesson. One small model call reads only the step
 * titles and the board's text nodes and returns corrections for the lines that are ungrammatical,
 * use the wrong word, or are a fragment. Structure, layout and node ids are never touched: the call
 * sees text and ids, and a fix is applied only where both still match.
 */
import type { Env } from './platform';
import { generateWithProviderChain } from './providerChain';
import { extractJson } from './services/aiJsonParser';

export interface LessonTextLine {
  /** Stable within one lesson: `title:<step>` or `node:<step>:<node>`. */
  id: string;
  text: string;
}

export interface LessonTextFix {
  id: string;
  text: string;
}

/** The review call is a proofread, not a rewrite: a line is short and the answer is short too. */
export const REVIEW_LINE_MAX = 90;
export const REVIEW_LINES_MAX = 60;

const clean = (t: string) => t.replace(/\s+/g, ' ').trim();

/** Every line the reviewer is allowed to touch, in board order. */
export function collectLessonTextLines(lesson: any): LessonTextLine[] {
  const lines: LessonTextLine[] = [];
  const steps = Array.isArray(lesson?.steps) ? lesson.steps : [];
  steps.forEach((step: any, si: number) => {
    if (typeof step?.title === 'string' && clean(step.title)) lines.push({ id: `title:${si}`, text: clean(step.title) });
    const nodes = Array.isArray(step?.nodes) ? step.nodes : [];
    nodes.forEach((n: any, ni: number) => {
      if (n?.type === 'table' && Array.isArray(n.rows)) {
        // A table cell is a line of the lesson too. A wrong word there is unmissable: it sits in a box
        // the student reads as a definition, so cells go through the same proofread as the board text.
        n.rows.forEach((row: any, ri: number) => {
          if (!Array.isArray(row)) return;
          row.forEach((cell: any, ci: number) => {
            const text = typeof cell === 'string' ? clean(cell) : '';
            if (text) lines.push({ id: `cell:${si}:${ni}:${ri}:${ci}`, text });
          });
        });
        return;
      }
      if (n?.type !== 'text' || typeof n.text !== 'string') return;
      const text = clean(n.text);
      if (text) lines.push({ id: `node:${si}:${ni}`, text });
    });
  });
  return lines.slice(0, REVIEW_LINES_MAX);
}

export function buildTextReviewPrompt(lines: LessonTextLine[]): string {
  return `أنت مدقق لغوي عربي يقرأ سطور درس مكتوبة على سبورة تعليمية قبل عرضها على الطالب. مهمتك تصحيح اللغة فقط، لا التنسيق ولا ترتيب السطور.
السطور (كل سطر بمعرّفه):
${lines.map(l => `${l.id} :: ${l.text}`).join('\n')}

صحّح السطر إذا كان فيه واحد من هذه العيوب:
- خطأ نحوي أو صرفي، أو حرف جر خاطئ («يصل للأنهار» ← «يصل إلى الأنهار»).
- كلمة لا تعني ما تحتاجه الجملة، أو مصطلح علمي في غير موضعه («جزيء» بمعنى قطعة ← «جزء»).
- اسم معهود بلا «ال» حيث يلزمها («يسقط مطر» ← «يسقط المطر»).
- شظية ليست جملة تامة («يصل الآخر للأنهار» ← «ويصل الباقي إلى الأنهار»).
- تركيب منقول حرفيًا عن الإنجليزية، أو عامية في درس فصيح.
- خلية جدول (معرّفها يبدأ بـcell:) كلمة أو كلمتان فقط: صحّح الكلمة الخطأ أو التركيب الذي لا معنى له، ولا تزد الخلية على كلمتين، ولا تغيّر معلومة صحيحة.
- عنوان خطوة على شكل سؤال لا يجيب عنه السطر الأول من خطوته: أعد صياغة السطر الأول ليجيب عن السؤال صريحًا، ولا تغيّر عنوان الخطوة ولا المعنى.
لا تصحّح سطرًا سليمًا، ولا تغيّر معنى سطر، ولا تزد طوله على ${REVIEW_LINE_MAX} حرفًا، ولا تترجم ولا تخلط لغتين: السطر العربي يبقى عربيًا والإنجليزي يبقى إنجليزيًا. لا تذكر كلمة tryIt ولا تصف السبورة.

أعد JSON صالحًا فقط بهذا الشكل، وفيه السطور التي تحتاج تصحيحًا وحدها:
{"fixes":[{"id":"المعرّف كما جاء أعلاه","text":"السطر المصحّح"}]}
إن كانت كل السطور سليمة فأعد {"fixes":[]}.`;
}

/** Keep only fixes that name a line we sent, change its words, and stay short. */
export function parseTextReviewFixes(raw: unknown, lines: LessonTextLine[]): LessonTextFix[] {
  const byId = new Map(lines.map(l => [l.id, l.text]));
  const fixes = (raw as { fixes?: unknown })?.fixes;
  if (!Array.isArray(fixes)) return [];
  const out: LessonTextFix[] = [];
  const seen = new Set<string>();
  for (const f of fixes) {
    const id = typeof (f as any)?.id === 'string' ? (f as any).id.trim() : '';
    const text = typeof (f as any)?.text === 'string' ? clean((f as any).text) : '';
    const before = byId.get(id);
    if (!before || !text || seen.has(id)) continue;
    if (text === before || text.length > REVIEW_LINE_MAX) continue;
    seen.add(id);
    out.push({ id, text });
  }
  return out;
}

/** Apply the fixes to a copy of the lesson; anything that no longer matches is left alone. */
export function applyLessonTextFixes(lesson: any, fixes: LessonTextFix[]): any {
  if (!fixes.length || !Array.isArray(lesson?.steps)) return lesson;
  const byId = new Map(fixes.map(f => [f.id, f.text]));
  const steps = lesson.steps.map((step: any, si: number) => {
    const title = byId.get(`title:${si}`);
    const nodes = Array.isArray(step?.nodes)
      ? step.nodes.map((n: any, ni: number) => {
        if (n?.type === 'table' && Array.isArray(n.rows)) {
          const rows = n.rows.map((row: any, ri: number) => (Array.isArray(row)
            ? row.map((cell: any, ci: number) => byId.get(`cell:${si}:${ni}:${ri}:${ci}`) ?? cell)
            : row));
          return { ...n, rows };
        }
        if (n?.type !== 'text') return n;
        const text = byId.get(`node:${si}:${ni}`);
        return text && text !== n.text ? { ...n, text } : n;
      })
      : step?.nodes;
    return title && title !== step?.title ? { ...step, title, nodes } : nodes === step?.nodes ? step : { ...step, nodes };
  });
  return { ...lesson, steps };
}

type Generate = typeof generateWithProviderChain;

async function reviewLines(env: Env, lesson: any, lines: LessonTextLine[], generate: Generate = generateWithProviderChain): Promise<any> {
  if (!lines.length) return lesson;
  try {
    const result = await generate(env, [{ role: 'user', content: buildTextReviewPrompt(lines) }], {
      max_tokens: 1_500,
      temperature: 0.1,
      timeoutMs: 30_000,
      reasoning_effort: 'low',
      noReasoning: true,
      validateResponse: text => { extractJson(text); },
    });
    const fixes = parseTextReviewFixes(extractJson(result.text), lines);
    return fixes.length ? applyLessonTextFixes(lesson, fixes) : lesson;
  } catch (error) {
    // A proofread that fails must never cost the student the lesson.
    console.warn('lesson text review skipped:', error);
    return lesson;
  }
}

/** Review a whole lesson before it is returned. */
export async function reviewLessonText(env: Env, lesson: any, generate?: Generate): Promise<any> {
  return await reviewLines(env, lesson, collectLessonTextLines(lesson), generate);
}

/** Review one streamed step on its own; the wrapper keeps the ids stable for the apply step. */
export async function reviewLessonStep(env: Env, step: any, generate?: Generate): Promise<any> {
  const wrapped = { steps: [step] };
  const reviewed = await reviewLines(env, wrapped, collectLessonTextLines(wrapped), generate);
  return Array.isArray(reviewed?.steps) ? reviewed.steps[0] : step;
}
