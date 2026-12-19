import React, { useEffect, useRef, useState } from 'react';
import { PenTool, Star, Save, Loader2, AlertTriangle, Paperclip, X, Trash2 } from 'lucide-react';
import { SAMPLE_LESSONS } from '../../lib/whiteboard/sampleLessons';
import type { WhiteboardLesson } from '../../lib/whiteboard/lessonSchema';
import { loadSavedLessons, removeSavedLesson, saveReviewedLesson, setLessonLibraryAccount, validateAiLesson, validateBranchStep } from '../../lib/whiteboard/lessonDrafts';
import { tashkeelDensity } from '../../lib/whiteboard/lessonSchema';
import { askWhiteboardQuestion, generateWhiteboardLesson, planLessonParts, repairWhiteboardStep, streamWhiteboardLesson, type LessonAttachment, type LessonSourceCoverage } from '../../services/aiWorkerClient';
import { currentAccountId, deleteServerLesson, syncLessonToServer, syncLibraryFromServer } from '../../services/whiteboardLibrary';
import { canGenerateWhiteboardLesson } from '../../lib/whiteboard/access';
import { ensureBoardFonts } from '../../lib/whiteboard/textMetrics';
import { needsTableRepair, noteTableRepair, repairedStepHasTable } from '../../lib/whiteboard/comparisonTable';
import { asTextStep, rejoinSplitWords, arrowsConnectParts, drawingsOutsideBox, dropClosedBorders, hasArrowhead, isLocationStep, missingMapElements, needsArrow, stripOrphanArrows, stripUnjustifiedDrawings, summaryAsText } from '../../lib/whiteboard/drawingRules';
import { fitDrawingsToBox } from '../../lib/whiteboard/layout';
import WhiteboardPlayer, { type AskResult } from './WhiteboardPlayer';

export function WhiteboardLessonCard({ lang, isPremium, planName, defaultOpen = false }: { lang: 'ar' | 'en'; isPremium?: boolean; planName?: string; defaultOpen?: boolean }) {
  const isAr = lang === 'ar';
  const canGenerate = canGenerateWhiteboardLesson(isPremium, planName);
  const [open, setOpen] = useState(defaultOpen);
  const [saved, setSaved] = useState<WhiteboardLesson[]>(() => { try { return loadSavedLessons(); } catch { return []; } });
  const [selectedId, setSelectedId] = useState(SAMPLE_LESSONS[0].id);
  const [topic, setTopic] = useState(() => {
    // Cosmo can hand over a topic to explain; read it once.
    try { const t = sessionStorage.getItem('quizspace-whiteboard-topic'); if (t) { sessionStorage.removeItem('quizspace-whiteboard-topic'); return t.slice(0, 200); } } catch { /* ignore */ }
    return '';
  });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [draft, setDraft] = useState<WhiteboardLesson | null>(null);
  // A generation that produced no lesson must never leave another lesson's board on screen:
  // the card says so and offers a retry instead of quietly showing a sample.
  const [failed, setFailed] = useState(false);
  const [file, setFile] = useState<{ name: string; attachment: LessonAttachment } | null>(null);
  // Which part of a long uploaded document this board holds, and how many parts the file needs.
  const [sourceMeta, setSourceMeta] = useState<LessonSourceCoverage | null>(null);
  const partRef = useRef(1);
  const fileInputRef = useRef<HTMLInputElement>(null);

  // Point the cache at the signed-in account, then reconcile with the server library.
  // Until the migration lands (or while offline) the server calls no-op and the local list stays.
  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const uid = await currentAccountId();
      if (cancelled) return;
      setLessonLibraryAccount(uid);
      setSaved(loadSavedLessons());
      const merged = await syncLibraryFromServer();
      if (!cancelled && merged) setSaved(merged);
    })();
    return () => { cancelled = true; };
  }, []);
  const FILE_MAX = 10 * 1024 * 1024;
  const FILE_ACCEPT = '.pdf,.png,.jpg,.jpeg,.webp,.docx,.txt';
  const pickFile = async (f: File) => {
    setError(null);
    if (f.size > FILE_MAX) { setError(isAr ? 'الملف أكبر من 10 ميجابايت.' : 'The file is larger than 10 MB.'); return; }
    const data = await new Promise<string>((resolve, reject) => {
      const r = new FileReader();
      r.onload = () => resolve(String(r.result).split(',')[1] ?? '');
      r.onerror = () => reject(new Error('read failed'));
      r.readAsDataURL(f);
    });
    const mimeType = f.type || (f.name.toLowerCase().endsWith('.txt') ? 'text/plain' : 'application/octet-stream');
    setFile({ name: f.name, attachment: { data, mimeType, name: f.name } });
    setSourceMeta(null);
    partRef.current = 1;
    // Name the part before the writing starts, so the card says «الجزء 1 من 7» from the first second
    // and the same numbers afterwards.
    void planLessonParts({ data, mimeType, name: f.name }).then(plan => {
      if (!plan?.parts?.length) return;
      setSourceMeta({ partIndex: 1, partCount: plan.partCount, startChar: plan.parts[0].startChar, coveredChars: plan.parts[0].coveredChars, totalChars: plan.totalChars });
    }).catch(() => { /* the plan is a courtesy; generation still works without it */ });
  };

  const all = [...saved, ...SAMPLE_LESSONS.filter(s => !saved.some(l => l.id === s.id))];
  const lesson = draft ?? all.find(l => l.id === selectedId) ?? SAMPLE_LESSONS[0];
  // While a part of an uploaded file is being written the board holds nothing but the skeleton: a
  // library lesson's title in the picker row and the sample label above it are another subject's
  // heading sitting exactly where the answer will appear.
  const writingFile = busy && !!file;

  // The writer is told to draw by default, so a lesson of three steps or more with no drawing at all is
  // not the lesson we asked for: it goes back once with that reminder. Text-only steps are fine; a
  // whole lesson of them is not.
  const hasAnyInk = (l: { steps: { nodes: { type: string }[] }[] }) =>
    l.steps.some(st => st.nodes.some(n => ['path', 'line', 'curve', 'ellipse', 'rectangle', 'sticker', 'icon'].includes(n.type)));
  const NO_INK_REBUILD = 'الدرس جاء بلا أي رسم. القاعدة الافتراضية أن ترسم كل خطوة موضوعها شيء مادي (نهر، هرم، معبد، شمس، جبل، نبات، أداة، جسم، جهاز) بأحد التركيبات أعلاه، ولا تترك الخطوة بلا رسم إلا في خلاصة أو تعريف مجرد أو مقارنة عن اعتقاد. أعد الدرس بالخطوات نفسها مع رسم واضح في كل خطوة ملموسة.';

  // What a generated step is checked against before the board shows it. Three requirements, each one
  // a rule rather than a preference: a comparison is a table, a location step carries the three map
  // elements, and a drawing that carries nothing the step says (or repeats an earlier step's drawing)
  // is removed. A step that cannot meet them goes back exactly once with the reason; whatever still
  // fails is drawn honestly and the reason is left in window.__layoutFixes.
  const sendStepBack = async (step: { title?: string; narration?: string; nodes?: unknown[] }, kind: 'table' | 'map' | 'arrow' | 'bounds', reason: string, lessonTitle: string, lessonLang: 'ar' | 'en'): Promise<unknown | null> => {
    try {
      const res = await repairWhiteboardStep({ lang: lessonLang, lessonTitle, step: { title: step.title, narration: step.narration ?? '', nodes: step.nodes ?? [] }, reason, kind });
      const alone = validateAiLesson({ schema_version: 1, id: `repair-${kind}`, title: lessonTitle, lang: lessonLang, steps: [res.step] }, undefined, { generated: true });
      return alone.ok && alone.lesson ? res.step : null;
    } catch {
      return null;
    }
  };

  const settleStep = async (rawStep: unknown, index: number, warnings: string[] | undefined, title: string, lessonLang: 'ar' | 'en', earlierSteps: unknown[]): Promise<unknown> => {
    const label = `step ${index}`;
    const lessonTitle = title || topic.trim() || (isAr ? 'درس' : 'Lesson');
    let current = rawStep as { title?: string; narration?: string; intent?: string; nodes?: { type?: string }[] };

    // A word split across two pieces is a typo on the board, and the lesson own narration is the
    // evidence for joining it back: «يف يض» becomes «يفيض» when the narration says يفيض.
    const rejoined = rejoinSplitWords(current as never);
    if (rejoined.fixed.length) {
      noteTableRepair(`${label}: split word rejoined (${rejoined.fixed[0]}).`);
      current = rejoined.step as typeof current;
    }

    const need = needsTableRepair(current, warnings);
    if (need.needed) {
      const fixed = await sendStepBack(current, 'table', need.reason, lessonTitle, lessonLang);
      if (fixed && repairedStepHasTable(fixed)) {
        noteTableRepair(`${label}: table drawn after one repair (was: ${need.reason}).`);
        current = fixed as typeof current;
      } else {
        noteTableRepair(`${label}: comparison step came back without a table (${need.reason}); drawn as it is.`);
      }
    }

    // A drawing that leaves its rectangle is dropped by the renderer, and a lesson cannot come back
    // missing the thing it teaches: it goes back once to be redrawn inside the box.
    if (drawingsOutsideBox(current)) {
      const fixed = await sendStepBack(current, 'bounds', 'the drawing leaves its rectangle', lessonTitle, lessonLang);
      if (fixed && !drawingsOutsideBox(fixed as never)) {
        noteTableRepair(`${label}: drawing redrawn inside its rectangle.`);
        current = fixed as typeof current;
      } else {
        // It goes back once and can still come home outside the box. Dropping it there leaves the board
        // with nothing, so it is scaled into the box instead: the lesson keeps the thing it teaches.
        const scaleFixes: string[] = [];
        const clamped = fitDrawingsToBox((current.nodes ?? []) as never[], scaleFixes, label, true);
        noteTableRepair(`${label}: drawing still leaves its rectangle after one repair; ${scaleFixes.length ? scaleFixes[0].replace(`${label}: `, '') : 'the renderer keeps what fits.'}`);
        current = { ...current, nodes: clamped as never };
      }
    }

    if (isLocationStep(current)) {
      // No invented border: a closed outline is not Egypt's real coast, and a wrong outline is a wrong fact.
      // Only the closed strokes go, because the sea, the river and the delta often share one path.
      const unbordered = dropClosedBorders(current);
      if (unbordered.removed.length) {
        noteTableRepair(`${label}: closed border removed from the map step (${unbordered.removed[0]}).`);
        current = unbordered.step as typeof current;
      }
      const missing = missingMapElements(current);
      if (missing.length) {
        const fixed = await sendStepBack(current, 'map', missing.join('; '), lessonTitle, lessonLang);
        if (fixed && missingMapElements(fixed as typeof current).length === 0) {
          noteTableRepair(`${label}: map redrawn with its missing elements (${missing.join('; ')}).`);
          current = fixed as typeof current;
        } else {
          // A map with no sea is a border with nothing to identify it: the step becomes text instead.
          noteTableRepair(`${label}: location step kept missing ${missing.join('; ')} after one repair; drawn as a text step.`);
          current = asTextStep(current) as typeof current;
        }
      }
    }

    // A process or cycle board has to join cause to effect: labels with no arrowhead go back once.
    if (needsArrow(current)) {
      const fixed = await sendStepBack(current, 'arrow', 'labels with no arrow between them', lessonTitle, lessonLang);
      const fixedNodes = (fixed as { nodes?: { type?: string; d?: string }[] } | null)?.nodes;
      if (fixed && hasArrowhead(fixedNodes) && arrowsConnectParts(fixed as never)) {
        noteTableRepair(`${label}: arrows drawn between the parts of the process.`);
        current = fixed as typeof current;
      } else {
        // Arrows that join nothing are a shape carrying nothing the step says: the drawing goes.
        const orphaned = stripOrphanArrows(current);
        if (orphaned.removed.length) {
          noteTableRepair(`${label}: the arrows join nothing on the board after one repair; the drawing was removed (${orphaned.removed[0]}).`);
          current = orphaned.step as typeof current;
        } else {
          noteTableRepair(`${label}: process board still has no arrow after one repair; drawn as it is.`);
        }
      }
    }

    // A summary recaps words: a drawing there repeats an earlier step or names nothing in its caption.
    const summarized = summaryAsText(current);
    if (summarized.removed.length) {
      noteTableRepair(`${label}: summary drawn as text (${summarized.removed[0]}).`);
      current = summarized.step as typeof current;
    }

    const stripped = stripUnjustifiedDrawings(current, earlierSteps as never[]);
    if (stripped.removed.length) {
      noteTableRepair(`${label}: ${stripped.removed.length} drawing(s) removed (${stripped.removed.join('; ')}).`);
      current = stripped.step as typeof current;
    }
    return current;
  };

  /** The whole-lesson path (an uploaded file, or the one-shot retry): the same checks, step by step. */
  const settleLessonSteps = async (lesson: WhiteboardLesson, warnings: string[], model?: string): Promise<WhiteboardLesson> => {
    let changed = false;
    const steps: unknown[] = [];
    for (let i = 0; i < lesson.steps.length; i++) {
      const mine = warnings.filter(w => w.startsWith(`step ${i + 1},`));
      const fixed = await settleStep(lesson.steps[i], i + 1, mine, lesson.title, lesson.lang, lesson.steps.slice(0, i));
      if (fixed !== lesson.steps[i]) changed = true;
      steps.push(fixed);
    }
    if (!changed) return lesson;
    const rechecked = validateAiLesson({ ...lesson, steps }, model, { generated: true });
    if (rechecked.ok && rechecked.lesson) return rechecked.lesson;
    // One repaired step can fail the whole-lesson check, and the old fallback then threw every repair
    // away and drew the shape the repair had just removed (a closed border kept after it was dropped,
    // a map with no sea). Adopt the repairs one step at a time instead, and leave on the board which
    // ones the checker refused, so a discarded repair is never silent.
    const kept: unknown[] = [];
    const refused: string[] = [];
    steps.forEach((step, i) => {
      if (step === lesson.steps[i]) { kept.push(step); return; }
      const alone = validateAiLesson({ ...lesson, steps: [step] as never }, model, { generated: true });
      if (alone.ok && alone.lesson) { kept.push(step); return; }
      kept.push(lesson.steps[i]);
      refused.push(`step ${i + 1} kept as it arrived (${(alone.errors ?? []).slice(0, 1).join('; ') || 'the checker refused it'})`);
    });
    noteTableRepair(`lesson: whole-lesson check refused the repaired lesson (${(rechecked.errors ?? []).slice(0, 2).join('; ') || 'no reason given'}); ${refused.length ? refused.join('; ') : 'every repaired step adopted on its own'}.`);
    return { ...lesson, steps: kept as WhiteboardLesson['steps'] };
  };

  /** Returns true when a lesson (possibly with fewer steps than asked, but at least 3) was produced from the stream. */
  const streamGenerate = async (): Promise<boolean> => {
    const stableId = `ai-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
    let header: Record<string, unknown> = {};
    const rawSteps: unknown[] = [];
    // Steps are repaired in order, one at a time, so a step is shown once and only after its table
    // question is settled; the stream itself never waits for a repair it does not need.
    let stepChain: Promise<void> = Promise.resolve();
    const build = (model?: string) => validateAiLesson({ ...header, schema_version: header.schema_version ?? 1, lang: header.lang ?? lang, steps: rawSteps }, model, { generated: true });
    const show = (model?: string) => {
      const checked = build(model);
      if (checked.ok && checked.lesson) {
        // Diagnostic while the band fit is being verified on the live board: the draft the player gets.
        (window as unknown as { __draft?: unknown }).__draft = checked.lesson;
        setDraft({ ...checked.lesson, id: stableId });
        return true;
      }
      return false;
    };
    try {
      const { model } = await streamWhiteboardLesson(topic.trim(), lang, 5, file?.attachment, {
        onHeader: h => { header = h; },
        onStep: st => {
          // The writer sometimes puts the lesson title after the steps, so the streamed header arrives empty.
          // Without a title every step fails validation, so the first step's title stands in for it.
          if (typeof header.title !== 'string' || !header.title.trim()) {
            const t = (st as { title?: unknown })?.title;
            if (typeof t === 'string' && t.trim()) header = { ...header, title: t.trim() };
          }
          // Only keep a step that passes on its own, so one bad step never blocks the others.
          const alone = validateAiLesson({ ...header, schema_version: header.schema_version ?? 1, lang: header.lang ?? lang, steps: [st] }, undefined, { generated: true });
          // Why a step was thrown away, kept where a person can read it after a short lesson:
          // a generation that returns two steps has to say which steps died and what was wrong with them.
          const diag = ((window as unknown as { __lessonDiag?: { steps: unknown[] } }).__lessonDiag ??= { steps: [] });
          diag.steps.push(alone.ok ? { ok: true } : { ok: false, errors: (alone.errors ?? []).slice(0, 4) });
          if (!alone.ok) console.warn('[lesson] step dropped', alone.errors);
          if (alone.ok) {
            const lessonLang: 'ar' | 'en' = header.lang === 'en' ? 'en' : lang;
            const lessonTitle = typeof header.title === 'string' ? header.title : topic.trim();
            stepChain = stepChain.then(async () => {
              const fixed = await settleStep(st, rawSteps.length + 1, alone.warnings, lessonTitle, lessonLang, rawSteps);
              rawSteps.push(fixed);
              show();
            });
          }
        },
      });
      await stepChain;
      if (rawSteps.length >= 3 && show(model)) { setFile(null); return true; }
    } catch (e: any) {
      if (e?.status === 401 || e?.status === 403 || e?.status === 422 || e?.status === 400) throw e;
      if (rawSteps.length >= 3 && show()) { setFile(null); return true; }
    }
    setDraft(null);
    return false;
  };

  const generate = async () => {
    if (!canGenerate) return;
    setBusy(true); setError(null);
    setFailed(false);
    // A generation that keeps retrying is a generation that failed: give the whole run a deadline so the
    // customer never watches a spinner that quietly stopped.
    // A file is written section by section, so it needs more time than a single topic prompt; the
    // deadline still exists so nobody watches a spinner that quietly stopped.
    const deadline = Date.now() + (file ? 300_000 : 150_000);
    try {
      // Layout measures the real board font, so make sure it is in before the lesson is checked.
      await ensureBoardFonts();
      // Stream first: the board starts playing as soon as step 1 is valid. Any stream failure falls back to the one-shot call below.
      // A file is always written by the sectioned path, never streamed from one prompt: streaming a long
      // document teaches its beginning and silently drops the rest.
      const streamed = file ? false : await streamGenerate();
      let lastProblems: string[] = [];
      if (streamed) {
        const d = (window as unknown as { __draft?: { steps: { nodes: { type: string }[] }[] } }).__draft;
        if (d && d.steps.length >= 3 && hasAnyInk(d)) return;
        lastProblems = [NO_INK_REBUILD];
      }
      // The model sometimes produces overlapping layouts or unknown node/icon names; the checker rejects those and we retry with the exact problems fed back.
      for (let attempt = 0; attempt < 3; attempt++) {
        if (Date.now() > deadline) {
          setDraft(null);
          setFailed(true);
          setError(isAr ? 'توليد الدرس استغرق وقتًا أطول من المعتاد وتوقفنا. أعد المحاولة بعد قليل.' : 'Generating the lesson took too long, so we stopped. Please try again in a moment.');
          return;
        }
        const res = await generateWhiteboardLesson(topic.trim(), lang, 5, lastProblems.length ? lastProblems : undefined, file?.attachment, partRef.current);
        const checked = validateAiLesson(res.lesson, res.model, { generated: true });
        if (checked.ok && checked.lesson) {
          // The teacher voice needs diacritized narration; regenerate when the model skipped the tashkeel, but never fail the lesson on the last attempt.
          const weakTashkeel = checked.lesson.lang === 'ar'
            && checked.lesson.steps.some(st => tashkeelDensity(st.narration) < 0.15);
          if (weakTashkeel && attempt < 2) {
            lastProblems = ['اكتب narration بالتشكيل الكامل: ضع الحركات (فتحة، ضمة، كسرة، سكون، شدة، تنوين) على حروف كل جملة تقريبًا، مثل: «الشَّمْسُ نَجْمٌ يَدُورُ حَوْلَهُ كُلُّ شَيْءٍ». النصوص على السبورة تبقى بدون تشكيل.'];
            continue;
          }
          if (checked.lesson.steps.length >= 3 && !hasAnyInk(checked.lesson) && attempt < 2) {
            lastProblems = [NO_INK_REBUILD];
            continue;
          }
          // A comparison step that arrived as prose gets its table here, before the board shows it.
          const withTables = await settleLessonSteps(checked.lesson, checked.warnings, res.model);
          setDraft(withTables);
          setSourceMeta(res.source ?? null);
          // The file stays attached while the document has parts left to teach, so continuing can
          // reach the next part; it is dropped once the whole file has been covered.
          const moreParts = !!res.source && res.source.partIndex < res.source.partCount;
          if (!moreParts) setFile(null);
          return;
        }
        lastProblems = checked.errors;
      }
      // A rebuild that never produced drawings still leaves the streamed lesson on screen: a
      // lesson with fewer pictures is better than a student staring at a failure notice.
      const streamedDraft = (window as unknown as { __draft?: WhiteboardLesson }).__draft;
      if (streamed && streamedDraft) { setDraft(streamedDraft); return; }
      setDraft(null);
      setFailed(true);
      setError(isAr ? 'تعذر تجهيز الدرس على السبورة. جرّب موضوعًا آخر أو أعد المحاولة.' : 'Could not lay the lesson out on the board. Try again or change the topic.');
    } catch {
      setFailed(true);
      // Whatever the service said, the student reads one Arabic sentence, and it never repeats the
      // notice below it.
      setError(isAr ? 'تعذر توليد الدرس الآن. أعد المحاولة بعد قليل.' : 'Could not generate the lesson just now. Try again in a moment.');
    } finally { setBusy(false); }
  };

  const onAsk = async (question: string, ctx: { lesson: WhiteboardLesson; stepIndex: number; boardImage?: string }): Promise<AskResult> => {
    const cur = ctx.lesson.steps[ctx.stepIndex];
    // One retry when the answer fails validation or layout.
    let lastErrors: string[] = [];
    for (let attempt = 0; attempt < 2; attempt++) {
      const res = await askWhiteboardQuestion({ question, lang: ctx.lesson.lang, lessonTitle: ctx.lesson.title, step: { title: cur.title, narration: cur.narration, nodes: cur.nodes }, ...(ctx.boardImage ? { boardImage: ctx.boardImage } : {}) });
      const checked = validateBranchStep(res.step, ctx.lesson, ctx.stepIndex);
      if (checked.ok && checked.step) return { ok: true, step: checked.step };
      lastErrors = checked.errors;
    }
    return { ok: false, error: (isAr ? 'تعذر تجهيز شرح مرتب لهذا السؤال، جرّب صياغة أخرى. ' : 'Could not build a clean explanation for that question, try rephrasing. ') + lastErrors.slice(0, 1).join(' ') };
  };

  const confirmAndSave = () => {
    if (!draft) return;
    const next = saveReviewedLesson(draft);
    setSaved(next); setSelectedId(draft.id); setDraft(null);
    void syncLessonToServer(draft);
  };

  const removeLesson = (id: string) => {
    const next = removeSavedLesson(id);
    setSaved(next);
    if (selectedId === id) setSelectedId(next[0]?.id ?? SAMPLE_LESSONS[0].id);
    void deleteServerLesson(id);
  };

  return (
    <section data-testid="whiteboard-lesson-card" className="bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 rounded-3xl p-5 sm:p-6 space-y-4" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <button type="button" onClick={() => setOpen(o => !o)} aria-expanded={open} className="w-full flex items-center justify-between gap-3 cursor-pointer">
        <span className="flex items-center gap-3">
          <span className="p-2.5 rounded-2xl bg-[#EE8361]/15 text-[#d9603b]"><PenTool className="w-5 h-5" /></span>
          <span>
            <span className="block font-display font-black text-base text-slate-900 dark:text-white">{isAr ? 'درس على السبورة' : 'Whiteboard lesson'}</span>
            <span className="block text-xs text-slate-500 dark:text-slate-400 font-medium">
              {isAr ? 'شاهد الشرح يُكتب ويُرسم خطوة بخطوة مع الصوت.' : 'Watch the explanation being written and drawn step by step, with voice.'}
            </span>
          </span>
        </span>
        <span className="text-xs font-black text-primary">{open ? (isAr ? 'إخفاء' : 'Hide') : (isAr ? 'افتح' : 'Open')}</span>
      </button>
      {open && (
        <div className="space-y-3 pt-1">
          {canGenerate ? (
            <div className="flex flex-wrap items-center gap-2">
              <input value={topic} onChange={e => setTopic(e.target.value)} maxLength={400} placeholder={isAr ? 'اكتب موضوع الدرس (مثال: دورة الماء)' : 'Lesson topic (e.g. the water cycle)'}
                className="flex-1 min-w-[180px] rounded-xl border border-slate-200 dark:border-slate-700 bg-transparent px-3 py-2 text-xs" aria-label={isAr ? 'موضوع الدرس' : 'Lesson topic'} />
              <button type="button" onClick={() => { partRef.current = 1; void generate(); }} disabled={busy || (topic.trim().length < 3 && !file)} className="uipro-btn-tactile inline-flex items-center gap-2 bg-primary text-white font-black text-xs px-4 py-2.5 rounded-xl disabled:opacity-50">
                {busy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Star className="w-4 h-4" />}{isAr ? 'ولّد درسًا بالذكاء الاصطناعي' : 'Generate with AI'}
              </button>
              <input ref={fileInputRef} type="file" accept={FILE_ACCEPT} className="hidden" aria-hidden="true"
                onChange={e => { const f = e.target.files?.[0]; if (f) void pickFile(f); e.target.value = ''; }} />
              <button type="button" onClick={() => fileInputRef.current?.click()} disabled={busy} aria-label={isAr ? 'أرفق ملفًا للدرس' : 'Attach a lesson file'} data-testid="lesson-attach"
                className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 dark:border-slate-700 px-3 py-2.5 text-xs font-black disabled:opacity-50">
                <Paperclip className="w-4 h-4" />{isAr ? 'من ملف' : 'From file'}
              </button>
              {file && (
                <span className="inline-flex items-center gap-1.5 rounded-xl bg-primary/10 text-primary px-2.5 py-1.5 text-[11px] font-black" data-testid="lesson-file-chip">
                  {file.name}
                  <button type="button" onClick={() => setFile(null)} aria-label={isAr ? 'أزل الملف' : 'Remove file'} className="hover:text-rose-500"><X className="w-3.5 h-3.5" /></button>
                </span>
              )}
            </div>
          ) : (
            <p data-testid="whiteboard-upgrade-note" className="flex items-center gap-2 text-xs rounded-xl bg-amber-50 dark:bg-amber-500/10 text-amber-700 dark:text-amber-300 px-3 py-2 font-bold">
              <Star className="w-4 h-4 shrink-0" />{isAr ? 'توليد الدروس بالذكاء الاصطناعي متاح لمشتركي الباقة الذهبية والماسية فقط. الدرس التجريبي أدناه متاح للجميع.' : 'AI lesson generation is available on the Gold and Diamond plans only. The sample lesson below is open to everyone.'}
            </p>
          )}
          {error && <p role="alert" className="flex items-center gap-2 text-xs text-rose-500"><AlertTriangle className="w-4 h-4" />{error}</p>}
          {busy && file && (
            <p data-testid="whiteboard-file-progress" className="flex items-center gap-2 text-xs rounded-xl bg-sky-50 dark:bg-sky-500/10 text-sky-800 dark:text-sky-200 px-3 py-2 font-bold">
              <Loader2 className="w-4 h-4 animate-spin shrink-0" />
              {sourceMeta && sourceMeta.partCount > 1
                ? (isAr
                  ? `يُجهَّز الجزء ${sourceMeta.partIndex} من ${sourceMeta.partCount} من ملفك الآن. الملف طويل، وهذا الجزء قد يستغرق دقيقتين.`
                  : `Preparing part ${sourceMeta.partIndex} of ${sourceMeta.partCount} of your file now. A long file takes about two minutes per part.`)
                : (isAr
                  ? 'ملفك يُجهَّز على أجزاء، لأن الملف طويل. قد يستغرق هذا الجزء دقيقتين.'
                  : 'Your file is long, so the lesson is prepared in parts. This part may take a couple of minutes.')}
            </p>
          )}
          {sourceMeta && sourceMeta.partCount > 1 && draft && (
            <div data-testid="whiteboard-source-parts" className="rounded-2xl border border-sky-300/60 bg-sky-50 dark:bg-sky-500/10 p-3 text-xs space-y-2">
              <p className="font-black text-sky-800 dark:text-sky-200">
                {isAr
                  ? `هذا الدرس يغطي الجزء ${sourceMeta.partIndex} من ${sourceMeta.partCount} من ملفك: من الحرف ${sourceMeta.startChar.toLocaleString('en-US')} إلى الحرف ${sourceMeta.coveredChars.toLocaleString('en-US')} من ${sourceMeta.totalChars.toLocaleString('en-US')}.`
                  : `This lesson covers part ${sourceMeta.partIndex} of ${sourceMeta.partCount} of your file: characters ${sourceMeta.startChar.toLocaleString('en-US')} to ${sourceMeta.coveredChars.toLocaleString('en-US')} of ${sourceMeta.totalChars.toLocaleString('en-US')}.`}
              </p>
              {sourceMeta.partIndex < sourceMeta.partCount ? (
                <>
                  <p className="text-sky-700/80 dark:text-sky-200/80">
                    {isAr ? 'بقية الملف لم تُشرح بعد. تابع بالجزء التالي ليُدرَّس الملف كاملًا.' : 'The rest of the file has not been taught yet. Continue with the next part to cover it.'}
                  </p>
                  <button type="button" data-testid="whiteboard-next-part" disabled={busy}
                    onClick={() => { partRef.current = sourceMeta.partIndex + 1; void generate(); }}
                    className="inline-flex items-center gap-1.5 bg-primary text-white font-black px-3 py-2 rounded-xl disabled:opacity-50">
                    {isAr ? `تابع بالجزء ${sourceMeta.partIndex + 1} من ${sourceMeta.partCount}` : `Continue with part ${sourceMeta.partIndex + 1} of ${sourceMeta.partCount}`}
                  </button>
                </>
              ) : (
                <p className="text-sky-700/80 dark:text-sky-200/80">
                  {isAr ? 'هذا آخر جزء في الملف، والدرس غطى الملف كله.' : 'This is the last part of the file; the lesson covered all of it.'}
                </p>
              )}
            </div>
          )}

          {!draft && !writingFile && all.length > 1 && (
            <div className="flex items-center gap-2">
              <select value={selectedId} onChange={e => { setSelectedId(e.target.value); setFailed(false); }} className="rounded-xl border border-slate-200 dark:border-slate-700 bg-transparent text-xs font-black px-3 py-2" aria-label={isAr ? 'دروسي المحفوظة' : 'My saved lessons'}>
                {all.map(l => <option key={l.id} value={l.id}>{l.title}{l.metadata.source === 'ai' ? ' (AI)' : ` (${isAr ? 'مثال' : 'example'})`}</option>)}
              </select>
              {lesson.metadata.source === 'ai' && (
                <button type="button" onClick={() => removeLesson(lesson.id)} aria-label={isAr ? 'احذف هذا الدرس' : 'Delete this lesson'} data-testid="lesson-delete"
                  className="inline-flex items-center gap-1 rounded-xl border border-slate-200 dark:border-slate-700 px-2.5 py-2 text-xs font-black text-rose-500">
                  <Trash2 className="w-3.5 h-3.5" />
                </button>
              )}
            </div>
          )}
          {draft && !busy && (
            <div className="rounded-2xl border border-amber-300/60 bg-amber-50 dark:bg-amber-500/10 p-3 text-xs space-y-2" data-testid="whiteboard-draft-banner">
              <p className="font-black text-amber-700 dark:text-amber-300">{isAr ? 'مسودة مولّدة بالذكاء الاصطناعي: راجع الشرح والرسوم قبل الاعتماد. قد تحتوي أخطاء في المعلومة أو التنسيق.' : 'AI-generated draft: review the explanation and drawings before approving. It may contain factual or layout mistakes.'}</p>
              <p className="text-amber-700/80 dark:text-amber-200/80">{isAr ? 'شاهد الدرس كاملًا قبل الاعتماد، ولا تعتمد شرحًا لا تفهمه.' : 'Watch the whole lesson before approving, and do not approve an explanation you do not understand.'}</p>
              <div className="flex gap-2">
                <button type="button" onClick={confirmAndSave} className="inline-flex items-center gap-1.5 bg-primary text-white font-black px-3 py-2 rounded-xl"><Save className="w-4 h-4" />{isAr ? 'راجعته، احفظه في حسابي' : 'Reviewed, save to my account'}</button>
                <button type="button" onClick={() => setDraft(null)} className="border border-slate-300 dark:border-slate-600 font-black px-3 py-2 rounded-xl">{isAr ? 'تجاهل' : 'Discard'}</button>
              </div>
            </div>
          )}
          {failed && !draft ? (
            <div className="rounded-2xl border border-rose-300/60 bg-rose-50 dark:bg-rose-500/10 p-4 space-y-2 text-xs" data-testid="whiteboard-generate-failed" role="status">
              <p className="font-black text-rose-600 dark:text-rose-300">
                {isAr ? 'لم يُنشأ الدرس، ولا شيء آخر عُرض مكانه.' : 'The lesson was not created, and nothing else was shown in its place.'}
              </p>
              <p className="text-rose-600/80 dark:text-rose-200/80">
                {isAr ? 'لم يتغيّر شيء على السبورة. أعد المحاولة، أو غيّر الموضوع، أو اختر درسًا من قائمتك.' : 'Nothing on the board has changed. Try again, change the topic, or pick a lesson from your list.'}
              </p>
              <button type="button" onClick={generate} disabled={busy || (topic.trim().length < 3 && !file)}
                className="inline-flex items-center gap-1.5 bg-primary text-white font-black px-3 py-2 rounded-xl disabled:opacity-50">
                {busy ? <Loader2 className="w-4 h-4 animate-spin" /> : <Star className="w-4 h-4" />}{isAr ? 'أعد المحاولة' : 'Try again'}
              </button>
            </div>
          ) : (
            <>
              {!draft && !writingFile && SAMPLE_LESSONS.some(s => s.id === lesson.id) && (
                <p className="text-[11px] font-black text-slate-500 dark:text-slate-400" data-testid="whiteboard-sample-label">
                  {isAr ? 'درس مثال جاهز، ليس الدرس الذي طلبته.' : 'A ready-made example lesson, not the lesson you asked for.'}
                </p>
              )}
              {busy && file ? (
                // While a part of an uploaded file is being written the board shows a skeleton, never a
                // library lesson: a fractions lesson sitting where the answer will appear is the wrong
                // subject on the board, whatever the label above it says.
                <div className="space-y-3" data-testid="whiteboard-generating-skeleton" aria-busy="true">
                  <div className="h-4 w-40 rounded bg-slate-200/70 dark:bg-slate-700/60 animate-pulse" />
                  <div className="rounded-3xl border border-slate-200/70 dark:border-slate-800 p-4">
                    <div className="h-56 rounded-2xl bg-slate-100 dark:bg-slate-800/60 animate-pulse" />
                  </div>
                  <p className="text-xs font-bold text-slate-500 dark:text-slate-400">
                    {isAr ? 'يُبنى هذا الجزء على السبورة الآن، وسيظهر هنا فور جهوزه.' : 'This part is being built on the board now; it will appear here as soon as it is ready.'}
                  </p>
                </div>
              ) : (
                <>
                  <h3 className="font-display font-black text-sm text-slate-900 dark:text-white">{lesson.title}</h3>
                  <WhiteboardPlayer key={lesson.id + lesson.metadata.status} lesson={lesson} onAsk={canGenerate ? onAsk : undefined} />
                </>
              )}
            </>
          )}
        </div>
      )}
    </section>
  );
}

export default WhiteboardLessonCard;
