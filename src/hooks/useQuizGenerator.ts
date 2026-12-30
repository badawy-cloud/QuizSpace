import { prepareExtractedQuestion } from '../lib/prepareExtractedQuestion';
import { draftQuestionsFromJob } from '../lib/draftQuestionsFromJob';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import React from 'react';
import { createQuiz } from '../lib/db';
import { dedupeGeneratedQuestions, filterValidGeneratedQuestions } from '../lib/quizGenerationValidation';
import { Question, Quiz, GeneratedQuiz } from '../types';
import type { GenerationCoverage } from '../types';
import { generateQuizWithFallback, validateAndCleanQuiz } from './useQuizzes';
import { ocrAttachment } from '../lib/cosmoOcr';
import { createExtractionJob, getExtractionJob, generateQuizFromTranscription, generateQuizFromFileStreaming, uploadTempGenerateFile } from '../services/aiWorkerClient';
import { recordScanPage, scanRunKey } from '../lib/scanPageLedger';
import { withPageTimeout } from '../lib/pageRequestTimeout';
import { mergeGenerationCoverage, publishGenerationCoverage } from '../lib/generationCoverage';
import { mergeExtractedRows } from '../lib/mergeExtractedQuestions';
import { parsePdfTextLayerRejection, pdfTextLayerRejectionNotice } from '../lib/pdfTextLayerRejection';
import { PageRequestPacer, isRateLimitedError } from '../lib/pageRequestPacer';
import { rereadUnreadablePages } from '../lib/scanPageReread';
import { capRowsToPageNumbering } from '../lib/pageRowCap';
import { renderPdfPageImage } from '../lib/renderPdfPageImage';
import { attachPdfFiguresInBrowser } from '../lib/pdfFiguresClient';
import { ANSWER_KEY_BAND_FROM, readAnswerKeyBands } from '../lib/pageAnswerKeyBand';
import { scanReadAccounting } from '../lib/scanReadAccounting';
import { OCR_REFUSAL_MESSAGE, outcomeIsRefusal, refusalRecord } from '../lib/ocrRefusal';
import { findPageCardBands } from '../lib/pageCardCrop';
import { printedKeyBlock } from '../lib/cardPrintedAnswers';
import { numberingIsPaperWide, reconcileWithPrintedKey } from '../lib/printedKeyReconcile';
import { parseAnswerKeyTable } from '../../worker/src/transcriptionAnswerKey';
import { applyBadgeIdentity, applyPrintedLetters, optionIndexForPrintedText, type PageBlock } from '../lib/badgeIdentity';


export interface ProgressState {
  current: number;
  total: number;
  percentage?: number;
  stage: 'scanning' | 'extracting' | 'analyzing' | 'generating' | 'solving' | 'saving' | 'complete';
  message: string;
}

export function formatExtractionEta(createdAt: string, processedChunks: number, totalChunks: number | null): string | null {
  if (!totalChunks || processedChunks < 1 || processedChunks >= totalChunks) return null;
  const startedAt = new Date(createdAt).getTime();
  if (!Number.isFinite(startedAt)) return null;
  const elapsedSeconds = Math.max(1, Math.round((Date.now() - startedAt) / 1000));
  const remainingSeconds = Math.max(1, Math.round((elapsedSeconds / processedChunks) * (totalChunks - processedChunks)));
  if (remainingSeconds < 60) return `الوقت المتبقي التقريبي: أقل من دقيقة.`;
  return `الوقت المتبقي التقريبي: نحو ${Math.ceil(remainingSeconds / 60)} دقيقة.`;
}

// Zero is the UI sentinel for automatic count. Derive a working target from
// source size instead of silently forcing every automatic quiz to 40 items.
export function normalizeGenerationQuestionCount(totalQuestions: number, sourceLength = 0): number {
  const requested = Number(totalQuestions);
  if (Number.isInteger(requested) && requested > 0) return Math.min(requested, 500);
  const estimatedFromSource = Math.ceil(Math.max(0, Number(sourceLength) || 0) / 400);
  return Math.min(500, Math.max(10, estimatedFromSource));
}

export async function generateQuestionBatches(options: {
  prompt: string;
  totalQuestions: number;
  batchSize: number;
  excludedQuestions: string[];
  automatic: boolean;
  onProgress: (completed: number, totalBatches: number, batchNumber: number) => void;
  generate?: typeof generateQuizWithFallback;
}): Promise<{ questions: any[]; title: string; description: string; lastError: Error | null; duplicatesRemoved: number }> {
  const generate = options.generate ?? generateQuizWithFallback;
  const batchCount = Math.ceil(options.totalQuestions / options.batchSize);
  const results: Array<{ index: number; data: GeneratedQuiz | null; error: Error | null }> = [];
  let nextIndex = 0;
  // Every stem already dealt joins the exclusion list for the next batch.
  // The batches used to share one empty list, so batch two happily rewrote
  // batch one's questions and the run arrived short after dedupe.
  const excluded = [...options.excludedQuestions];
  const dealt: any[] = [];
  let duplicatesRemoved = 0;

  // The text provider is currently a single-provider path. Parallel browser
  // requests make 429/503 bursts much more likely and leave the UI at 0/N
  // while both large responses are waiting. Keep this recovery path serial;
  // the worker owns bounded concurrency for sources that can safely use it.
  const worker = async () => {
    while (nextIndex < batchCount) {
      const index = nextIndex++;
      const amount = Math.min(options.batchSize, options.totalQuestions - index * options.batchSize);
      options.onProgress(index * options.batchSize, batchCount, index + 1);
      try {
        const data = await generate(options.prompt, amount, [...excluded], options.automatic);
        const valid = filterValidGeneratedQuestions([...dealt, ...(data?.questions || [])]);
        const fresh = dedupeGeneratedQuestions(valid);
        duplicatesRemoved += fresh.duplicateCount;
        dealt.length = 0;
        dealt.push(...fresh.questions);
        for (const question of fresh.questions) {
          const stem = String(question?.text || '').trim();
          if (stem && !excluded.includes(stem)) excluded.push(stem);
        }
        results.push({ index, data, error: null });
      } catch (error) {
        results.push({ index, data: null, error: error instanceof Error ? error : new Error(String(error)) });
      }
    }
  };

  await worker();
  results.sort((a, b) => a.index - b.index);
  return {
    questions: dealt,
    title: results.find(result => result.data?.title)?.data?.title || '',
    description: results.find(result => result.data?.description)?.data?.description || '',
    lastError: results.find(result => result.error)?.error || null,
    duplicatesRemoved,
  };
}

/**
 * A page is read on its own, so the same paper question can come back from two pages and both reach
 * the editor: dr. Mona's paper gave three copies of two of its questions. The worker dedupes inside
 * one request only, so the merge across pages keeps the first row of a stem and drops the repeats.
 */
function stemKey(text: unknown): string {
  return String(text || '')
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function pushUniqueByStem(target: any[], rows: unknown[]): number {
  const seen = new Set(target.map(row => stemKey(row?.text)));
  let added = 0;
  for (const row of rows || []) {
    const key = stemKey((row as any)?.text);
    if (!key || seen.has(key)) continue;
    seen.add(key);
    target.push(row);
    added += 1;
  }
  return added;
}

export function useQuizGenerator() {
  const queryClient = useQueryClient();
  const [progress, setProgress] = React.useState<ProgressState | null>(null);
  // How many repeated questions the last run collapsed, so the page can say so.
  const [duplicatesRemoved, setDuplicatesRemoved] = React.useState(0);

  const generatorMutation = useMutation({
    mutationFn: async (params: {
      type: 'topic' | 'pasted_text' | 'file_direct';
      topic?: string;
      text?: string;
      fileUri?: string;
      fileUploadName?: string;
      sourceFile?: File;
      existingJobId?: string;
      mimeType?: string;
      scanPdfPages?: boolean;
      totalPages?: number;
      extractionMode?: 'literal' | 'generate';
      customInstruction?: string;
      totalQuestions: number;
      userId: string;
      creatorName: string;
      category: string;
      persist?: boolean;
    }) => {
      const {
        type,
        topic,
        text,
        fileUri,
        fileUploadName,
        sourceFile,
        existingJobId,
        mimeType,
        scanPdfPages,
        totalPages,
        extractionMode,
        customInstruction,
        totalQuestions,
        userId,
        creatorName,
        category,
        persist = true,
      } = params;

      setDuplicatesRemoved(0);
      window.dispatchEvent(new CustomEvent('quizspace:generation-coverage-clear'));

      const automaticCount = totalQuestions <= 0 && type !== 'file_direct';
      const sourceLength = type === 'pasted_text' ? (text || '').length : type === 'topic' ? (topic || '').length : 0;
      const generationQuestionCount = type === 'file_direct'
        ? totalQuestions
        : normalizeGenerationQuestionCount(totalQuestions, sourceLength);

      setProgress({
        current: 0,
        total: generationQuestionCount,
        stage: 'generating',
        message: type === 'file_direct'
          ? `جاري قراءة الملف «${fileUploadName || sourceFile?.name || 'المستند المرفوع'}» وتحضير محتواه...`
          : 'جاري الاتصال بمزود الذكاء الاصطناعي... قد يستغرق استلام الدفعة الأولى بضع لحظات.',
      });

      let accumulatedQuestions: any[] = [];
      let lastGenerationError: Error | null = null;
      let finalTitle = '';
      let finalDescription = '';
      let fileGenerationCoverage: GenerationCoverage | undefined;

      // Smaller responses finish more reliably under provider load and expose
      // progress after each completed batch instead of waiting at 0/N.
      const BATCH_SIZE = 10;

      // One implementation, used by the branch that decides a file is a scan and by the branch that
      // learns it from the worker: a PDF whose own text layer cannot be read is drawn here, in the
      // browser, because the worker has no canvas. A second copy of this flow would drift.
      const runScannedPdfPipeline = async (): Promise<void> => {
        if (existingJobId) throw new Error('تعذر استئناف مسح PDF قديم. أعد رفع الملف لإكمال القراءة.');
    const file = sourceFile || (fileUri ? await fetch(fileUri.startsWith('data:') ? fileUri : `data:${mimeType || 'application/pdf'};base64,${fileUri}`).then(response => response.blob()).then(blob => new File([blob], fileUploadName || 'source.pdf', { type: mimeType || 'application/pdf' })) : null);
        if (!file || (file.type !== 'application/pdf' && !file.name.toLowerCase().endsWith('.pdf'))) throw new Error('تعذر العثور على ملف PDF لمسح صفحاته.');
        const scanTimer = Date.now();
        const dataUrl = await new Promise<string>((resolve, reject) => {
          const reader = new FileReader();
          reader.onerror = () => reject(new Error('تعذر قراءة ملف PDF.'));
          reader.onload = () => typeof reader.result === 'string' ? resolve(reader.result) : reject(new Error('تعذر قراءة ملف PDF.'));
          reader.readAsDataURL(file);
        });
        // One pacer for the whole run, created before the first expensive call, because every call this
        // run makes counts against the same 8-a-minute budget: the whole-file read, the per-page
        // re-reads, the answer-key band and the page generations. It used to be created after the
        // re-reads and used only for the page loop, so a seven-page paper spent eight OCR calls back to
        // back, the budget was gone before the first page was generated, and the run stopped at two
        // pages with two 429s. Pacing costs about two minutes on a paper this size and finishes it.
        const pacer = new PageRequestPacer();
        await pacer.beforeRequest();
        const ocr = await ocrAttachment({ name: file.name, data: dataUrl.slice(dataUrl.indexOf(',') + 1), mimeType: 'application/pdf', visionProvider: 'cerebras' });
        // A page that failed is treated like a page that came back empty: the run keeps what the other
        // pages gave, and the reader is told which pages are missing from the count. Aborting here gave
        // them nothing at all, which is how a seven-page paper arrived as "3 من 3".
        // A refusal is not a paper with nothing in it. The route answers 200 and hands back pages with
        // no text, which would otherwise become "your pages were not read" - a statement about the
        // member's file when the fault was the service's. Say it once, plainly, before spending the
        // per-page reads on a service that is not answering.
        if (outcomeIsRefusal(ocr)) {
          console.error(refusalRecord(ocr));
          throw new Error(OCR_REFUSAL_MESSAGE);
        }
        const pageCount = ocr.pages;
        const pageNumbers = Array.from({ length: pageCount }, (_, index) => index + 1);
        const recoveredPageNumbers = [...ocr.text.matchAll(/^--- صفحة (\d+) ---$/gm)].map(match => Number(match[1]));
        if (ocr.truncated || recoveredPageNumbers.length !== pageCount || recoveredPageNumbers.some((page, index) => page !== pageNumbers[index])) {
          const missing = pageNumbers.find(page => !recoveredPageNumbers.includes(page)) || 1;
          throw new Error(`الصفحة ${missing} ما اتقريتش. لم يتم إنشاء اختبار من قراءة ناقصة.`);
        }
        // A page that came back empty is named, not thrown away and not hidden: the run continues with
        // the pages it did read, and the banner says which ones are missing from the count.
        const unreadPages = [...new Set([
          ...(ocr.emptyPages || []),
          ...ocr.failed,
        ])].sort((a, b) => a - b);
        // The text pages' own lines, with the file's font weight, so the route can read the answers from the
        // document instead of asking a model to guess them. Absent for a file that was all images.
        // A file counts as having its own text only when most of its pages carry one. A scan often
        // has a stray text layer on a cover page or a stamped footer, and reading a whole scan
        // because of that one page is what sent dozens of parts into a single request.
        const textPages = Array.isArray((ocr as any).textPages) ? (ocr as any).textPages.length : 0;
        const textLayerDominant = Boolean(ocr.lines && ocr.lines.length) && textPages >= Math.ceil(pageCount * 0.5);
        const textLayerLines = textLayerDominant ? ocr.lines : null;
        let result: GeneratedQuiz & { warnings?: string[]; coverage?: any };
        if (extractionMode === 'generate') {
          // OCR only reads the lecture; generation itself goes to the gateway
          // agent pool (generate-questions) with the whole material at once.
          setProgress({ current: 0, total: pageCount, stage: 'generating', message: 'قرأنا شرح الملف، جارٍ توليد أسئلة جديدة عند الايجنت...' });
          result = await generateQuizFromTranscription({
            transcription: ocr.text, pageCount, customInstruction,
            extractionMode: 'generate', requestedQuestionCount: totalQuestions,
            sourceFileName: file.name,
          }) as GeneratedQuiz & { warnings?: string[]; coverage?: any };
        } else if (textLayerLines) {
          // A file with its own text is read whole: the analyser needs every line at once to pair a
          // stem with its own options, and that path is the one that reads a paper completely.
          result = await generateQuizFromTranscription({ transcription: ocr.text, pageCount, customInstruction, lines: textLayerLines }) as GeneratedQuiz & { warnings?: string[]; coverage?: any };
        } else {
          // A scan is read a page at a time. Sent whole, its transcription sections into dozens of
          // parts, which no single request can finish: the connection dies mid-file, the worker is
          // killed with it, and the generation is spent for nothing. One page is one request, and a
          // page that fails costs its own rows instead of the file.
          const pageTexts = ocr.text.split(/^--- صفحة \d+ ---$/m).slice(1);
          let parts = pageTexts.length ? pageTexts : [ocr.text];
          // A page whose reading lost its text is re-read as an image here, before any of it is sent.
          // Each page goes to the route as its own small paper, so the route judges the paper signal on
          // that one reading: an empty reading is not "a page with no questions", it is "not a question
          // paper", and the route composes instead of copying. That is how a page of check marks turned
          // into invented questions that the not-in-source gate then dropped. Repair the reading first.
          const reread = await rereadUnreadablePages({
            pages: parts,
            pageNumbers: parts.map((_, index) => recoveredPageNumbers[index] || index + 1),
            onReread: pageNumber => setProgress({
              current: 0,
              total: parts.length,
              stage: 'scanning',
              message: `جارٍ إعادة قراءة الصفحة ${pageNumber} من ${pageCount} كصورة...`,
            }),
            readPageAsImage: async pageNumber => {
              const rendered = await renderPdfPageImage(file, pageNumber);
              await pacer.beforeRequest();
              const imageOcr = await ocrAttachment({ name: rendered.name, data: rendered.data, mimeType: rendered.mimeType });
              return imageOcr.text;
            },
            // A page the whole-page read could not rescue is read one card at a time: the page's own
            // rules give the cards, one card per image is a question the reader cannot summarise, and
            // the answer each card prints in its band is handed to the route as the numbered key it
            // already knows how to check.
            readPageAsCards: async pageNumber => {
              const bands = await findPageCardBands(file, pageNumber);
              if (bands.length < 2) return '';
              const cardTexts: string[] = [];
              for (let cardIndex = 0; cardIndex < bands.length; cardIndex += 1) {
                const band = bands[cardIndex];
                // The page is one row of the bar, so a card pass inside it has no counter of its own:
                // the message carries it instead, or the minute looks like a stall.
                setProgress({
                  current: 0,
                  total: parts.length,
                  stage: 'scanning',
                  message: `جارٍ قراءة الصفحة ${pageNumber} من ${pageCount} بطاقة بطاقة... (${cardIndex + 1} من ${bands.length})`,
                });
                const rendered = await renderPdfPageImage(file, pageNumber, { fromFraction: band.from, toFraction: band.to });
                await pacer.beforeRequest();
                const cardOcr = await ocrAttachment({ name: rendered.name, data: rendered.data, mimeType: rendered.mimeType });
                cardTexts.push(cardOcr.text);
              }
              const key = printedKeyBlock(cardTexts);
              return [cardTexts.join('\n\n'), key.text].filter(Boolean).join('\n\n');
            },
            onCardRead: pageNumber => setProgress({
              current: 0,
              total: parts.length,
              stage: 'scanning',
              message: `جارٍ قراءة الصفحة ${pageNumber} من ${pageCount} بطاقة بطاقة...`,
            }),
          });
          parts = reread.pages;
          // A page that names the paper's own answer key but carries no table of it is read again
          // from the band below the cards, where the grid sits. That grid is the paper's answer for
          // every question; without it the keys on the page are the model's guesses.
          const answerKey = await readAnswerKeyBands({
            pages: parts,
            pageNumbers: parts.map((_, index) => recoveredPageNumbers[index] || index + 1),
            readPageBand: async pageNumber => {
              const rendered = await renderPdfPageImage(file, pageNumber, { fromFraction: ANSWER_KEY_BAND_FROM });
              await pacer.beforeRequest();
              const imageOcr = await ocrAttachment({ name: rendered.name, data: rendered.data, mimeType: rendered.mimeType });
              return imageOcr.text;
            },
          });
          parts = answerKey.pages;
          // A page that is still empty after the re-read is named, not sent: a request on it would only
          // be told again that it holds nothing.
          reread.unread.forEach(pageNumber => { if (!unreadPages.includes(pageNumber)) unreadPages.push(pageNumber); });
          // The pacer is the run's own, created above so every expensive call is counted by it.
          // What this run has read, so the fallback loop can skip the pages this one already produced
          // instead of reading the whole paper again.
          // The ledger is cleared once per user action, in the creator, not here: this pipeline can run
          // twice for one click (the creator's fallback re-enters it after an exception), and clearing
          // it here made the second pass forget every page the first had read and read the whole paper
          // again - fourteen AI requests where seven do, with a second, differently worded copy of
          // every question handed to the merge.
          const scanKey = scanRunKey(file);
          const merged: any = { title: '', description: '', questions: [], warnings: [] as string[] };
    // Pages that returned more questions than they number: the cap keeps the page's own count.
    const cappedPages: string[] = [];
          const partCoverages: any[] = [];
          let failedPages = 0;
          // What each page actually returned. The banner's "read" count comes from these rows, not
          // from whether a coverage record happened to arrive with them.
          const pageOutcomes: Array<{ pageNumber: number; rows: number; hasCoverage: boolean }> = [];
          // What the print gave and what the guard kept, over the whole paper: a run has to be able to
          // say how many answers came from the card's print and how many the writer's own answer held.
          const printGuard = { filled: 0, keptWriter: 0, conflicts: 0 };
          // Badge identity across the paper: rows identified by wording, answers taken from each
          // card's printed line or tick.
          const allBlocks: PageBlock[] = [];
          for (let index = 0; index < parts.length; index += 1) {
            const pageNumber = recoveredPageNumbers[index] || index + 1;
            if (!parts[index].trim()) {
              // Nothing was read off this page. Sending it would spend a request to be told so again.
              if (!unreadPages.includes(pageNumber)) unreadPages.push(pageNumber);
              continue;
            }
            setProgress({
              current: index,
              total: parts.length,
              percentage: Math.round((index / parts.length) * 100),
              stage: 'extracting',
              message: `جارٍ استخراج أسئلة الصفحة ${pageNumber} من ${pageCount}...`,
            });
            try {
              // Each request is its own one-page document: the marker says page 1 and the count says 1,
              // because the route checks the two against each other and rejects a page 7 marker with a
              // count of 1. Pages are also spaced out: eleven requests back to back is what earns a 429.
              await pacer.beforeRequest();
              let part: GeneratedQuiz & { warnings?: string[]; coverage?: any };
              try {
                part = await withPageTimeout(generateQuizFromTranscription({
                  transcription: `--- صفحة 1 ---\n${parts[index]}`,
                  pageCount: 1,
                  customInstruction,
                }), `الصفحة ${pageNumber}`) as GeneratedQuiz & { warnings?: string[]; coverage?: any };
              } catch (pageError) {
                // A page that failed is retried as that page, not skipped and not folded into the
                // next one: a 502 on page 3 and a 429 later in the same run is what left a whole page
                // group out of the draft, and which page it hit moved between runs. The retry sends
                // parts[index] again, so the page a response is written into cannot shift.
                if (isRateLimitedError(pageError)) {
                  // A refusal waits out the limiter's own window before the page is tried again.
                  pacer.onRateLimited();
                } else {
                  // A provider failure is worth one more try after a short pause: the page's own rows
                  // are the only copy of that page's questions, and dropping it costs the whole group.
                  await new Promise(resolve => setTimeout(resolve, 4_000));
                }
                await pacer.beforeRequest();
                part = await withPageTimeout(generateQuizFromTranscription({
                  transcription: `--- صفحة 1 ---\n${parts[index]}`,
                  pageCount: 1,
                  customInstruction,
                }), `الصفحة ${pageNumber}`) as GeneratedQuiz & { warnings?: string[]; coverage?: any };
              }
              if (part.coverage) partCoverages.push(part.coverage);
              if (!merged.title && part.title) merged.title = part.title;
              if (!merged.description && part.description) merged.description = part.description;
              if (Array.isArray(part.questions)) {
                // A page cannot yield more questions than it numbers: one page returned 91 rows for
                // seven questions and every copy was kept.
                const capped = capRowsToPageNumbering<any>(part.questions, parts[index]);
                if (capped.capped) {
                  cappedPages.push(`${pageNumber} (${capped.rows.length})`);
                  part = { ...part, questions: capped.rows as any };
                }
                // Identity first, then the letter. Each row takes the badge number of the card whose
                // wording it carries — matched by stem, never by position, so a lost row shifts
                // nothing after it. Only then does the card's printed answer (or its tick) attach,
                // resolved through the option's printed text rather than the letter's index, because
                // the writer may return chips in stream order where أ sits last.
                const identity = applyBadgeIdentity(part.questions as any[], parts[index]);
                const letters = applyPrintedLetters(identity.rows, identity.blocks);
                printGuard.filled += letters.filled;
                printGuard.keptWriter += letters.keptWriter;
                printGuard.conflicts += letters.conflicts.length;
                part = { ...part, questions: letters.rows as any };
                allBlocks.push(...identity.blocks);
                mergeExtractedRows(merged.questions, part.questions);
                recordScanPage(scanKey, index, part.questions, parts[index]);
              }
              if (part.warnings?.length) merged.warnings.push(...part.warnings);
              // A page that came back with questions is read; one that came back with none is not,
              // whether the worker explained it or not. Counting only the parts that sent coverage is
              // what let a seven-page run report "4 من 4" with three pages silently missing.
              const returnedRows = Array.isArray(part.questions) ? part.questions.length : 0;
              // A page that came back with questions was read. It used to be named unread whenever its
              // coverage record was missing, which described a 47-question draft as coming from pages
              // nobody had read. Rows are the evidence; coverage is the paperwork.
              pageOutcomes.push({ pageNumber, rows: returnedRows, hasCoverage: Boolean(part.coverage) });
            } catch (error) {
              failedPages += 1;
              merged.warnings.push(`تعذر استخراج أسئلة الصفحة ${pageNumber}: ${error instanceof Error ? error.message : String(error)}`);
              if (!unreadPages.includes(pageNumber)) unreadPages.push(pageNumber);
            }
          }
          console.info('SCAN-ANSWER-GUARD', JSON.stringify(printGuard));
          if (!merged.questions.length) throw new Error(merged.warnings[0] || 'تعذر استخراج أسئلة من صفحات الملف.');
          if (failedPages) merged.warnings.push(`تعذر استخراج أسئلة ${failedPages} من ${parts.length} صفحات.`);
          // The paper's own key, applied across the whole paper. The route reads the table and uses it
          // only inside the page that carries it, which on a page-at-a-time read means it never meets
          // the questions it describes. Where it parses cleanly it wins; a row it says nothing about is
          // left exactly as it was read.
          const parsedKey = parseAnswerKeyTable(parts.join('\n\n'));
          // Only when the rows carry the paper's own numbers. A transcription that restarts its
          // numbering on every page gives the key the wrong question to correct.
          const rowNumbers = (merged.questions as any[]).map(question => Number(question?.number)).filter(value => Number.isInteger(value) && value > 0);
          const printedKey = parsedKey && numberingIsPaperWide(rowNumbers) ? parsedKey : null;
          const keyReconcile = printedKey
            ? reconcileWithPrintedKey(merged.questions as any[], printedKey.entries, (question: any, letter: number) => {
              // The key's letter becomes an option through the card's own chips where they were
              // read; a row whose card was not parsed keeps the letter-as-index reading only when
              // its answer did not already come from that card's printed line.
              const block = allBlocks.find(entry => entry.number === Number(question?.number));
              const text = block?.optionsByLetter.get(letter);
              if (text) return optionIndexForPrintedText(question.options, text);
              // The card was read but its chip for this letter was not (a column read can dump
              // chips at the foot of the page). The printed line's own words still resolve; the
              // letter as an index does not — أ printed last makes index 0 the ب chip, and that
              // fallback turned two right answers wrong on the generated Arabic paper.
              if (block?.printedText && block.printedLetter === letter) {
                return optionIndexForPrintedText(question.options, block.printedText);
              }
              if (block) return -1;
              return question?.printedKeyIndex !== undefined ? -1 : letter;
            })
            : { questions: merged.questions, filled: 0, corrected: 0, conflicts: [] as Array<{ number: number; read: number | null; key: number }> };
          if (printedKey) merged.questions = keyReconcile.questions;
          result = merged;
          // One owner for the arithmetic the banner shows: which pages are unread, and how many of the
          // file's pages were read. It is the same number in the sentence and in the record.
          const accounting = scanReadAccounting({
            pageCount: parts.length,
            outcomes: pageOutcomes,
            unreadWithoutOutcome: unreadPages,
          });
          const unread = accounting.unread;
    if (cappedPages.length) {
      merged.warnings.push(`و${cappedPages.length} صفحة رجّعت أسئلة أكثر من عدد أسئلتها، فاحتفظنا بعددها: ${cappedPages.join('، ')}.`);
    }
          // One sentence for both cases, because to the reader they are one thing: the page was not read.
          const unreadSentence = unread.length
            ? `الصفحة ${unread.join('، ')} من ${parts.length} ما اتقريتش، فأسئلتها ناقصة من العدد ده.`
            : '';
          let coverage = partCoverages.length ? mergeGenerationCoverage(partCoverages, merged.questions.length) : null;
          if (unreadSentence) {
            // The number the reader sees has to account for every page in the file, or a 24-question
            // result looks like the whole paper. The sentence does not wait for coverage: a run whose
            // provider sent none would otherwise keep the exact silence this names, and the count it
            // prints would still claim every page was read.
            coverage = coverage
              ? {
                ...coverage,
                // The denominator is the file's own page count, not the sum of the parts that
                // reported: a reader counting pages would otherwise be told every page was read.
                sectionCount: accounting.sectionCount,
                sectionsProcessed: accounting.sectionsProcessed,
                warnings: [...new Set([...(coverage.warnings || []), unreadSentence])],
              }
              : {
                sourceChars: ocr.text.length,
                sectionCount: accounting.sectionCount,
                sectionsProcessed: accounting.sectionsProcessed,
                sectionsFailed: 0,
                sectionsEmpty: 0,
                questionsWithoutMarkedAnswer: 0,
                groundingDropSamples: [],
                questionsProposed: merged.questions.length,
                questionsRepaired: 0,
                questionsDropped: 0,
                droppedByReason: { tooFewOptions: 0, unresolvableAnswerKey: 0, unsupportedGrounding: 0, duplicates: 0 },
                questionsReturned: merged.questions.length,
                warnings: [unreadSentence],
              };
          }
          result.coverage = coverage || undefined;
        }
        console.info('Scanned-PDF quiz pipeline timing', { pageCount, ocrWallMs: ocr.wallMs, totalWallMs: Date.now() - scanTimer, transcriptionChars: ocr.text.length, warnings: result.warnings, coverage: result.coverage });
        accumulatedQuestions = result.questions || [];
        fileGenerationCoverage = result.coverage;
        finalTitle = result.title || '';
        // Published when this call is the one that fills the editor. The creator's own fallback path
        // publishes the same event when it is the one that fills it, and it runs after this one has
        // failed, so the banner always describes the questions the editor actually holds.
        if (result.coverage) window.dispatchEvent(new CustomEvent('quizspace:generation-coverage', { detail: result.coverage }));
        finalDescription = result.description || '';
        if (ocr.warnings?.length) console.warn('OCR transcription source-match warnings', ocr.warnings);
      };
      if (type === 'topic') {
        const generated = await generateQuestionBatches({
          prompt: topic || '',
          totalQuestions: generationQuestionCount,
          batchSize: BATCH_SIZE,
          excludedQuestions: [],
          automatic: automaticCount,
          onProgress: (current, totalBatches, batchNumber) => setProgress({
            current,
            total: generationQuestionCount,
            stage: 'generating',
            message: `جاري توليد الدفعة ${batchNumber} من ${totalBatches} (${current}/${generationQuestionCount} سؤال)...`,
          }),
        });
        accumulatedQuestions = generated.questions;
        if (generated.duplicatesRemoved > 0) setDuplicatesRemoved(generated.duplicatesRemoved);
        finalTitle = generated.title;
        finalDescription = generated.description;
        lastGenerationError = generated.lastError;
      } else if (type === 'pasted_text') {
        const sourceText = text || '';
        const arabicChars = (sourceText.match(/[\u0600-\u06FF]/g) || []).length;
        const latinChars = (sourceText.match(/[A-Za-z]/g) || []).length;
        const sourceIsEnglish = latinChars >= 8 && latinChars >= arabicChars * 5;
        const generated = await generateQuestionBatches({
          // Do not prefix an English source with Arabic: the Worker uses the
          // prompt language as a fallback signal when deciding output language.
          prompt: sourceIsEnglish
            ? `Source text for the quiz. Write the title, description, questions, options, answers, and explanations in English only. Do not translate into Arabic.\n\n${sourceText}`
            : `النص المصدر للأسئلة:\n\n${sourceText}`,
          totalQuestions: generationQuestionCount,
          batchSize: BATCH_SIZE,
          excludedQuestions: [],
          automatic: automaticCount,
          onProgress: (current, totalBatches, batchNumber) => setProgress({
            current,
            total: generationQuestionCount,
            stage: 'generating',
            message: `جاري تحليل النص وتوليد الدفعة ${batchNumber} من ${totalBatches} (${current}/${generationQuestionCount} سؤال)...`,
          }),
        });
        accumulatedQuestions = generated.questions;
        if (generated.duplicatesRemoved > 0) setDuplicatesRemoved(generated.duplicatesRemoved);
        finalTitle = generated.title;
        finalDescription = generated.description;
        lastGenerationError = generated.lastError;
      } else if (type === 'file_direct' && scanPdfPages) {
        await runScannedPdfPipeline();
      } else if (type === 'file_direct' && extractionMode === 'generate' && !existingJobId) {
        // Direct synchronous stream: file -> agent -> questions in one
        // response. No extraction_jobs polling/resume for generation.
        let fileForStream = sourceFile;
        if (!fileForStream && fileUri) {
          const dataUrl = fileUri.startsWith('data:') ? fileUri : `data:${mimeType || 'application/pdf'};base64,${fileUri}`;
          const blob = await (await fetch(dataUrl)).blob();
          fileForStream = new File([blob], fileUploadName || 'source-document', { type: mimeType || 'application/pdf' });
        }
        if (!fileForStream) throw new Error('لم يتم العثور على محتوى المستند.');
        // Temp storage first, then the file goes to the agent with the
        // generation instructions (count/types in customInstruction).
        setProgress({ current: 0, total: 1, percentage: 3, stage: 'analyzing', message: 'بيتم تجهيز الملف…' });
        const tempPath = await uploadTempGenerateFile(fileForStream);
        // Backup copy in the same request for files that fit the body:
        // if the temp-storage download fails or returns non-file bytes,
        // the server generates from this instead of reporting no material.
        let backupBase64 = '';
        if (fileForStream.size <= 6 * 1024 * 1024) {
          const bytes = new Uint8Array(await fileForStream.arrayBuffer());
          let binary = '';
          for (let i = 0; i < bytes.length; i += 0x8000) {
            binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
          }
          backupBase64 = btoa(binary);
        }
        const streamed = await generateQuizFromFileStreaming(
          backupBase64,
          mimeType || fileForStream.type || 'application/pdf',
          customInstruction,
          event => setProgress({
            current: 0,
            total: 1,
            percentage: event.percentage ?? 5,
            stage: event.stage === 'generating' ? 'generating' : event.stage === 'checking' ? 'scanning' : 'analyzing',
            message: event.message || 'جارٍ توليد الأسئلة من شرح الملف…',
          }),
          'generate',
          totalQuestions || 0,
          fileUploadName || fileForStream.name,
          tempPath,
        );
        const fileQuestions = filterValidGeneratedQuestions(streamed.questions || []);
        const cleaned = persist
          ? validateAndCleanQuiz({ title: streamed.title, description: streamed.description, questions: fileQuestions })
          : {
              title: streamed.title?.trim() || 'اختبار مخصص جديد',
              description: streamed.description?.trim() || 'أسئلة مولدة من محتوى الملف',
              questions: draftQuestionsFromJob(fileQuestions),
            };
        if (!finalTitle && cleaned.title) finalTitle = cleaned.title;
        if (!finalDescription && cleaned.description) finalDescription = cleaned.description;
        accumulatedQuestions = cleaned.questions;
      } else if (type === 'file_direct') {
        setProgress({
          current: 0,
          total: 1,
          stage: 'scanning',
          message: existingJobId ? 'تم العثور على مهمة سابقة، جارٍ استئناف فحص المصدر...' : 'تم رفع الملف بشكل خاص، جارٍ فحص نوع المصدر وتجهيز أدوات القراءة...',
        });

        let job;
        if (existingJobId) {
          job = await getExtractionJob(existingJobId);
        } else {
          let fileForJob = sourceFile;
          if (!fileForJob && fileUri) {
            const dataUrl = fileUri.startsWith('data:') ? fileUri : `data:${mimeType || 'application/pdf'};base64,${fileUri}`;
            const response = await fetch(dataUrl);
            const blob = await response.blob();
            fileForJob = new File([blob], fileUploadName || 'source-document', { type: mimeType || 'application/pdf' });
          }
          if (!fileForJob) throw new Error('لم يتم العثور على محتوى المستند.');
          job = await createExtractionJob({
            file: fileForJob,
            sourceFileName: fileUploadName || fileForJob.name,
            extractionMode: extractionMode || 'literal',
            customInstruction,
            requestedQuestionCount: totalQuestions,
          });
        }
        let data: GeneratedQuiz | null = null;
        let usedScanFallback = false;
        // Resume inherits the job's own mode/count, not whatever the
        // create screen currently shows (pdfCount default made a resumed
        // generate job poll as literal/auto and show nothing).
        const effectiveMode = existingJobId ? (job.extractionMode || extractionMode) : extractionMode;
        const effectiveTotal = existingJobId ? (job.requestedQuestionCount || totalQuestions || 30) : (totalQuestions || 30);
        const pollBudgetMs = effectiveMode === 'generate'
          ? (effectiveTotal <= 5 ? 300_000 : effectiveTotal <= 20 ? 480_000 : 660_000)
          : 45 * 60 * 1000;
        const pollDeadline = Date.now() + pollBudgetMs;
        let pollDelayMs = 2_500;
        while (Date.now() < pollDeadline) {
          if (job.status === 'complete' && job.quiz) {
            data = job.quiz;
            break;
          }
          if (job.status === 'error') {
            const rejection = parsePdfTextLayerRejection(job.errorMessage);
            if (rejection) {
              // The worker said the file's own text layer is unreadable, which it cannot fix: it has no
              // canvas. This side draws the pages and reads them as images, the same flow a scan takes.
              await runScannedPdfPipeline();
              usedScanFallback = true;
              if (fileGenerationCoverage) {
                const notice = pdfTextLayerRejectionNotice(rejection);
                window.dispatchEvent(new CustomEvent('quizspace:generation-coverage', {
                  detail: { ...fileGenerationCoverage, warnings: [...(fileGenerationCoverage.warnings || []), notice] },
                }));
              }
              break;
            }
            throw new Error(job.errorMessage || 'تعذر استخراج أسئلة من هذا الملف.');
          }
          const totalChunks = job.totalChunks || 1;
          const reportedPercentage = Number.isFinite(job.progressPercentage)
            ? Math.min(100, Math.max(0, job.progressPercentage))
            : Math.round((job.processedChunks / totalChunks) * 100);
          const eta = formatExtractionEta(job.createdAt, job.processedChunks, job.totalChunks);
          const progressMessage = String(job.progressMessage || '');
          const progressStage: ProgressState['stage'] = /بناء|توليد|صياغة|generate|question/i.test(progressMessage)
            ? 'generating'
            : /تحليل|صورة|جدول|رسم|لغة|فحص|فتح|قراءة/i.test(progressMessage)
              ? 'analyzing'
              : 'extracting';
          setProgress({
            current: Math.min(job.processedChunks, totalChunks),
            total: totalChunks,
            percentage: reportedPercentage,
            stage: progressStage,
            message: [
              progressMessage || `جارٍ قراءة المصدر «${fileUploadName || sourceFile?.name || 'المستند'}» (${reportedPercentage}%).`,
              eta,
            ].filter(Boolean).join(' '),
          });
          await new Promise(resolve => window.setTimeout(resolve, pollDelayMs));
          try {
            job = await getExtractionJob(job.id);
            pollDelayMs = 2_500;
          } catch (error) {
            const typed = error as { status?: number; message?: string };
            const message = String(typed?.message || error || '').toLowerCase();
            if (typed?.status === 429 || /rate limit|too many requests|429/.test(message)) {
              pollDelayMs = Math.min(15_000, Math.max(5_000, pollDelayMs * 2));
              setProgress(prev => ({
                ...prev,
                message: 'الخادم مشغول مؤقتاً، سيتم استكمال متابعة الملف تلقائياً...'
              }));
              continue;
            }
            throw error;
          }
        }
        if (!data && !usedScanFallback) throw new Error('انتهت مهلة متابعة الاستخراج. افتح صفحة إنشاء الاختبار مجدداً لاستئناف المهمة.');

        // How the file was read, in the worker's own words. A text layer it could not trust is read as
        // page images instead of failing, and the member should hear that from the same banner as the
        // rest of the run rather than from a sentence buried in the quiz's description.
        if (!usedScanFallback && job.warnings?.length) {
          publishGenerationCoverage({
            sourceChars: 0,
            sectionCount: job.totalChunks || 1,
            sectionsProcessed: job.processedChunks || job.totalChunks || 1,
            sectionsFailed: 0,
            questionsProposed: data?.questions?.length || 0,
            questionsRepaired: 0,
            questionsDropped: 0,
            droppedByReason: { tooFewOptions: 0, unresolvableAnswerKey: 0, unsupportedGrounding: 0, duplicates: 0 },
            questionsReturned: data?.questions?.length || 0,
            warnings: job.warnings,
          });
        }

        if (!usedScanFallback && data?.questions && Array.isArray(data.questions)) {
          const fileQuestions = filterValidGeneratedQuestions(data.questions);
          const cleanedFileQuiz = persist
            ? validateAndCleanQuiz({
                title: data.title,
                description: data.description,
                questions: fileQuestions,
              })
            : {
                title: typeof data.title === 'string' && data.title.trim() ? data.title.trim() : 'اختبار مخصص جديد',
                description: typeof data.description === 'string' && data.description.trim() ? data.description.trim() : 'اختبار مستخرج من الملف',
                // The draft rows go through the same preparation as a saved quiz. This was the last
                // mapping still listing fields, and it is why p2's draft read 'no source' on a paper
                // whose own marks the worker had already recorded as marked.
                questions: draftQuestionsFromJob(fileQuestions),
              };
          if (!finalTitle && cleanedFileQuiz.title) finalTitle = cleanedFileQuiz.title;
          if (!finalDescription && cleanedFileQuiz.description) finalDescription = cleanedFileQuiz.description;
          accumulatedQuestions = cleanedFileQuiz.questions;

          // Validation logic for sequential numbering
          const sorted = [...accumulatedQuestions].sort((a, b) => (a.number || 0) - (b.number || 0));
          let expected = 1;
          const gaps: number[] = [];
          for (const q of sorted) {
            if (q.number && q.number > expected) {
              for (let m = expected; m < q.number; m++) gaps.push(m);
              expected = q.number + 1;
            } else if (q.number) {
              expected = q.number + 1;
            }
          }

          if (gaps.length > 0) {
            console.warn('Gaps detected in question numbering:', gaps);
            setProgress({
              current: accumulatedQuestions.length,
              total: Math.max(generationQuestionCount, accumulatedQuestions.length),
              stage: 'generating',
              message: `تم استخراج ${accumulatedQuestions.length} سؤالاً مع تصحيح ترقيم الأسئلة تلقائياً...`,
            });
          }
        }
      }

      // A repeated prompt used to vanish from the finished set without a word,
      // so the quiz arrived with fewer questions than the run claimed. Collapse
      // the repeats here, keep the count, and let the creator page say it out loud.
      const dedupeResult = dedupeGeneratedQuestions(accumulatedQuestions);
      if (dedupeResult.duplicateCount > 0) {
        accumulatedQuestions = dedupeResult.questions;
        setDuplicatesRemoved(dedupeResult.duplicateCount);
        console.warn(`Generation returned ${dedupeResult.duplicateCount} repeated question(s); kept one of each.`);
      }

      // The figure printed inside each question. The worker attaches these inside extraction
      // jobs, but a PDF from the web creator takes the scanned-page pipeline above and never
      // becomes a job, so without this the rows reach the editor bare. Rows a job already
      // gave an image keep it.
      if (type === 'file_direct' && sourceFile
        && (sourceFile.type === 'application/pdf' || sourceFile.name.toLowerCase().endsWith('.pdf'))) {
        const attached = await attachPdfFiguresInBrowser(accumulatedQuestions, sourceFile);
        if (attached) console.info('PDF figures attached to extracted questions', { attached });
      }

      // A file job must remain source-grounded. Never fill a short extraction
      // from the user's topic or from the first 3,000 characters: that silently
      // drops the book/document reference and produces unrelated questions.
      // The creator page will retry the same uploaded source in generation mode.
      if (type === 'file_direct' && !automaticCount && generationQuestionCount > 0 && accumulatedQuestions.length < generationQuestionCount) {
        if (extractionMode === 'generate') {
          throw new Error(`بعد فحص الأسئلة فضل ${accumulatedQuestions.length} من ${generationQuestionCount} مطلوبة (في أسئلة مكررة أو غير مكتملة). جرّب تاني.`);
        }
        throw new Error(`لم يُخرج المستخرج العدد المطلوب من الملف (${accumulatedQuestions.length}/${generationQuestionCount}). سيتم إعادة بناء الأسئلة من محتوى الملف نفسه دون استخدام نص المستخدم وحده.`);
      }

      // Top up to the requested count with real questions only. This used
      // to clone earlier questions with a «(تطبيق مكمل)» suffix when the
      // provider came back short, so the quiz silently held the same
      // question twice. Now: bounded extra attempts, each excluding every
      // stem already dealt and deduped on arrival; if the provider still
      // cannot fill the count, the quiz ships short and says so in the
      // progress line below instead of padding with copies.
      if (type !== 'file_direct' && !automaticCount && generationQuestionCount > 0 && accumulatedQuestions.length < generationQuestionCount) {
        const contextPrompt = type === 'topic'
          ? (topic || 'موضوع مخصص')
          : `صاغ أسئلة مكملة حول العنوان والمحتوى التالي لتكملة العدد المطلوب (${generationQuestionCount} سؤال):\nالعنوان: ${finalTitle || 'محتوى المستند'}\n\n${(text || '').slice(0, 3000)}`;
        for (let attempt = 0; attempt < 3 && accumulatedQuestions.length < generationQuestionCount; attempt += 1) {
          const missingCount = generationQuestionCount - accumulatedQuestions.length;
          setProgress({
            current: accumulatedQuestions.length,
            total: generationQuestionCount,
            stage: 'generating',
            message: `جاري استكمال العدد المطلوب (${accumulatedQuestions.length}/${generationQuestionCount} أسئلة)... توليد ${missingCount} أسئلة مكملة.`,
          });
          try {
            const extraData = await generateQuizWithFallback(
              contextPrompt,
              missingCount,
              accumulatedQuestions.map((q: any) => String(q?.text || '')),
            );
            const merged = dedupeGeneratedQuestions(
              filterValidGeneratedQuestions([...accumulatedQuestions, ...(extraData?.questions || [])]),
            );
            if (merged.duplicateCount > 0) {
              setDuplicatesRemoved((current) => current + merged.duplicateCount);
            }
            if (merged.questions.length === accumulatedQuestions.length) break;
            accumulatedQuestions = merged.questions;
          } catch (fillError) {
            console.warn('Supplementary question fill attempt notice:', fillError);
            break;
          }
        }
      }

      if (generationQuestionCount > 0 && accumulatedQuestions.length > generationQuestionCount) {
        accumulatedQuestions = accumulatedQuestions.slice(0, generationQuestionCount);
      }

      if (accumulatedQuestions.length === 0) {
        throw lastGenerationError || new Error('فشل توليد أي أسئلة صالحة للطلب المختار.');
      }

      // A shortfall after the top-up attempts is said out loud, never
      // shipped silently as if the requested count had arrived.
      if (type !== 'file_direct' && !automaticCount && generationQuestionCount > 0
        && accumulatedQuestions.length < generationQuestionCount) {
        throw new Error(`وصل ${accumulatedQuestions.length} من ${generationQuestionCount} سؤال مطلوب بعد محاولات الاستكمال. جرّب تاني عشان يوصلك العدد كامل.`);
      }

      setProgress({
        current: accumulatedQuestions.length,
        total: generationQuestionCount,
        stage: 'saving',
        message: 'جاري حفظ الاختبار بالكامل في قاعدة البيانات...',
      });

      const finalQuizTitle = finalTitle?.trim() || (type === 'topic' ? `اختبار: ${topic}` : 'اختبار مخصص جديد');
      const finalQuizDesc = finalDescription?.trim() || 'اختبار مخصص تم توليده بدقة كاملة بالذكاء الاصطناعي كوانتم.';

      // The row keeps its provenance (answerSource, reviewRequired, generatedBy): rebuilding it from a
      // fixed field list dropped the very thing that tells a key-sourced answer from a model's guess.
      const preparedQuestions: Question[] = accumulatedQuestions.map((q: any, idx: number) => prepareExtractedQuestion(q, idx));

      const unresolvedObjectiveQuestions = preparedQuestions.filter((question) =>
        question.type !== 'essay' && (question.correctIndex < 0 || question.correctIndex >= question.options.length)
      );
      if (persist && unresolvedObjectiveQuestions.length > 0) {
        throw new Error('تعذر حفظ الاختبار لأن بعض الإجابات الموضوعية غير مؤكدة. شغّل مرحلة حل الاختبار بعد الاستخراج أولاً.');
      }

      if (!persist) {
        setProgress({
          current: accumulatedQuestions.length,
          total: generationQuestionCount,
          percentage: 100,
          stage: 'solving',
          message: 'اكتمل استخراج الملف. الآن تبدأ مرحلة حل الاختبار ومراجعة الإجابات بدقة...',
        });
        const draftQuiz: Quiz = {
          id: '',
          title: finalQuizTitle,
          description: finalQuizDesc,
          creatorId: userId,
          creatorName: creatorName || 'صانع متميز',
          questions: preparedQuestions as Question[],
          totalPlays: 0,
          avgRating: 0,
          ratingsCount: 0,
          timeLimit: 0,
          createdAt: new Date().toISOString(),
          category: category || 'عام',
        };
        return {
          quiz: draftQuiz,
          questions: accumulatedQuestions,
          title: finalQuizTitle,
          description: finalQuizDesc,
          coverage: fileGenerationCoverage,
        };
      }

      const createdQuiz = await createQuiz({
        title: finalQuizTitle,
        description: finalQuizDesc,
        creatorId: userId,
        creatorName: creatorName || 'صانع متميز',
        questions: preparedQuestions,
        timeLimit: 0,
        category: category || 'عام',
      });

      setProgress({
        current: accumulatedQuestions.length,
        total: generationQuestionCount,
        stage: 'complete',
        message: generationQuestionCount > 0 && preparedQuestions.length < generationQuestionCount
          ? `تم توليد وحفظ ${preparedQuestions.length} سؤالاً من ${generationQuestionCount} مطلوبة؛ المزود لم يُكمل العدد ولم نكرر أسئلة لملئه.`
          : 'تم توليد وحفظ الاختبار بنجاح!',
      });

      if (fileUploadName) {
        console.log('Processed locally, no backend cleanup needed.');
      }

      queryClient.invalidateQueries({ queryKey: ['quizzes'] });

      return {
        quiz: createdQuiz,
        questions: accumulatedQuestions,
        title: finalQuizTitle,
        description: finalQuizDesc,
        coverage: fileGenerationCoverage,
      };
    },
  });

  return {
    generateAndSaveQuiz: generatorMutation.mutateAsync,
    duplicatesRemoved,
    clearDuplicatesNotice: () => setDuplicatesRemoved(0),
    isGenerating: generatorMutation.isPending,
    generationProgress: progress,
    generationError: generatorMutation.error ? (generatorMutation.error as Error).message : null,
    resetGeneration: () => {
      generatorMutation.reset();
      setProgress(null);
    },
  };
}
