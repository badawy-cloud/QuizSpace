/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import React from 'react';

import { Question, Quiz } from '../types';
import type { GenerationCoverage } from '../types';
import { mergeGenerationCoverage, publishGenerationCoverage } from '../lib/generationCoverage';
import { Plus, Trash2, Camera, Star, Bot, Wand2, Save, FileText, ChevronLeft, ChevronRight, Image as ImageIcon, HelpCircle, Clock, Check, MessageSquare, User, BookOpen, Tag, FolderOpen, XCircle, Search, Crown, Eye, ClipboardPaste, Type } from 'lucide-react';
import { createQuiz, updateQuiz, getQuizzes, getOwnedQuizWithAnswers, persistQuestionImages } from '../lib/db';
import { translations } from '../lib/i18n';
import { getApiUrl, getAppOrigin } from '../lib/origin';
import { supabase } from '../lib/supabaseClient';
import { mergeScannedFigureQuestions } from '../lib/mergeScannedFigureQuestions';
import { QuestionReviewSummary } from '../components/QuestionReviewSummary';
import { ScannedFileFallback } from '../components/ScannedFileFallback';
import FileProcessPageHeader, { type FileProcessResult } from '../components/FileProcessPageHeader';
import { fileProcessErrorMessage, fileProgressTitle, fileStartLabel, type FileProcessMode } from '../lib/fileProcessCopy';
import { isQuestionRow } from '../lib/questionRowShape';
import { answerProvenance, answerIsConfirmed, answerCorrectedByAudit, questionReviewFlags, REVIEW_FLAG_LABELS } from '../lib/questionReviewState';
import { aiSolveTargets, applyAiSolveProposals, buildAiSolvePrompt, parseAiSolveProposals, type AiSolveProposal } from '../lib/aiSolveProposals';
import { useQuizGenerator } from '../hooks/useQuizGenerator';
import { ocrAttachment } from '../lib/cosmoOcr';
import { beginFileUseRun, setCurrentFileUseKey } from '../lib/fileUseKey';
import { generateQuizFromTranscription, requestQuizTitle } from '../services/aiWorkerClient';
import { recordedScanRows, resetScanLedger, scanPageRowCount, scanPageTextAlreadyRead, scanPagesWithRows, scanRunKey } from '../lib/scanPageLedger';
import { withPageTimeout } from '../lib/pageRequestTimeout';
import { numberedQuestionLines, uncoveredQuestions } from '../../worker/src/extraction/coverageGap';
import { rereadUnreadablePages } from '../lib/scanPageReread';
import { capRowsToPageNumbering } from '../lib/pageRowCap';
import { applyBadgeIdentity, applyPrintedLetters, optionIndexForPrintedText, type PageBlock } from '../lib/badgeIdentity';
import { numberingIsPaperWide, reconcileWithPrintedKey } from '../lib/printedKeyReconcile';
import { parseAnswerKeyTable } from '../../worker/src/transcriptionAnswerKey';
import { renderPdfPageImage } from '../lib/renderPdfPageImage';
import { attachPdfFiguresInBrowser } from '../lib/pdfFiguresClient';
import { ANSWER_KEY_BAND_FROM, readAnswerKeyBands } from '../lib/pageAnswerKeyBand';
import { OCR_REFUSAL_MESSAGE, outcomeIsRefusal, refusalRecord } from '../lib/ocrRefusal';
import { renumberExtractedQuestions } from '../lib/renumberExtractedQuestions';
import { showToast } from '../components/Toast';
import { askAI, askAIStream, getRememberedExtractionJobId, clearRememberedExtractionJobId, listActiveExtractionJobs, rememberPendingExtractionJob, type AiChatAttachment, type ExtractionJob } from '../services/aiWorkerClient';
import DrivePicker from '../components/DrivePicker';
import ExtractionTerminalLog from '../components/ExtractionTerminalLog';
import { LiquidGlassSelect } from '../components/LiquidGlassSelect';
import { Icons8Icon } from '../components/Icons8Icon';
import QuestionMedia from '../components/QuestionMedia';
import { MainLogo } from '../components/MainLogo';
import BidiText from '../components/BidiText';
import ShinyText from '../components/ShinyText';
import OverlayPortal from '../components/OverlayPortal';
import { encryptMessage } from '../lib/encryption';
import { pdfItemsToText, isUnreadableTextLayer } from '../lib/pdfTextLines';
import { useSearchParams } from '../hooks/useSearchParams';
import {
  CREATE_METHODS,
  canonicalPathForCreateMethod,
  createMethodForLegacyMode,
  resolveCreateMethod,
  type CreateMethodSlug,
} from '../lib/createMethod';
import { resolveAppBasePath } from '../lib/appRoute';
import { peekStudyQuizFile, takeStudyQuizFile } from '../lib/studyHubV2';
import { applySourceAnswerKey, applyVerifiedAnswerReviews, normalizeSingleQuestionReviewResponse } from '../lib/extractedAnswerReview';
import { mergeExtractedRows } from '../lib/mergeExtractedQuestions';
import { PageRequestPacer } from '../lib/pageRequestPacer';
import { countVerifiedQuizQuestions, getInvalidQuizQuestions } from '../lib/quizSaveValidation';
import { cleanQuizText, sanitizeQuestionsForSave } from '../lib/sanitizeQuestionsForSave';
import { titleLooksLikeDocumentLine } from '../../worker/src/extraction/schemas';
import { filterGeneratedQuestionsByType } from '../lib/quizGenerationValidation';
import {
  clearExtractedQuizDraft,
  getQuizCreatorDraftKey,
  getQuizCreatorDraftOwnerId,
  loadExtractedQuizDraft,
  saveExtractedQuizDraft,
  type ExtractedQuizDraft,
} from '../lib/quizCreatorDraft';

interface QuizCreatedOptions {
  keepCreatorOpen?: boolean;
  quizId?: string;
}

interface QuizCreatorProps {
  userId: string;
  userName: string;
  userEmail?: string;
  onQuizCreated: (options?: QuizCreatedOptions) => void;
  quizToEdit?: Quiz | null;
  onCancelEdit?: () => void;
  lang?: 'ar' | 'en';
  onOpenAuthModal?: (mode: 'login' | 'register') => void;
  userPlan?: 'Free' | 'Silver' | 'Gold' | 'Diamond';
  isAdmin?: boolean;
}

function deriveLocalQuizTitle(fileName?: string): string {
  const baseName = String(fileName || '')
    .split(/[\\/]/).pop()
    ?.replace(/\.[a-z0-9]{1,8}$/i, '')
    .replace(/[._-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 100);
  return baseName || 'اختبار مستخرج من الملف';
}

function isGenericExtractionTitle(title?: string): boolean {
  return ['extracted quiz', 'اختبار مستخرج', 'اختبار مستخرج من الملف'].includes(String(title || '').trim().toLocaleLowerCase());
}

function safeExtractionProgressMessage(message: string | undefined, isAr: boolean): string {
  const fallback = isAr ? 'جاري معالجة الملف وتجهيز الاختبار...' : 'Processing the file and preparing the quiz...';
  const value = String(message || '').trim();
  if (!value) return fallback;
  const sanitized = value
    .replace(/\b(nemotron|mercury(?:-decide)?|openrouter|openai|groq|inception|xkiro|nvidia|nim)\b/gi, isAr ? 'المحرك' : 'the engine')
    .replace(/\b(?:ai\s+)?model\b/gi, isAr ? 'المحرك' : 'the engine')
    .replace(/\bprovider\b/gi, isAr ? 'المحرك' : 'the engine');
  return sanitized || fallback;
}

import * as pdfjsLib from 'pdfjs-dist';
import pdfjsWorkerUrl from 'pdfjs-dist/build/pdf.worker.mjs?url';

if (typeof window !== 'undefined') {
  pdfjsLib.GlobalWorkerOptions.workerSrc = pdfjsWorkerUrl;
}


// Extracts text page-by-page from an uploaded PDF
const extractTextFromPdf = async (file: File): Promise<string[]> => {
  const data = new Uint8Array(await file.arrayBuffer());
  const pdf = await pdfjsLib.getDocument({ data }).promise;
  const pageTexts: string[] = [];
  try {
    for (let i = 1; i <= pdf.numPages; i++) {
      const page = await pdf.getPage(i);
      try {
        const textContent = await page.getTextContent();
        const pageText = pdfItemsToText(textContent.items as any[]);
        pageTexts.push(pageText);
      } finally {
        page.cleanup();
      }
    }
  } finally {
    pdf.cleanup();
    await pdf.destroy();
  }
  return pageTexts;
};

interface HybridPagePart {
  pageNumber: number;
  type: 'text' | 'image';
  text?: string;
  imageBase64?: string;
}

interface ExtractionPart {
  partIndex: number;
  pages: number[];
  type: 'text' | 'image';
  textContent?: string;
  imageBase64?: string;
}

// Scanned PDFs have no readable text layer. Render their pages into tall JPEG batches (4 pages each) so the worker
// can read every batch like a phone photo. Files longer than the limit are rejected with a clear message.
const SCANNED_PDF_MAX_PAGES = 20;
const SCANNED_PDF_BATCH_PAGES = 4;
const renderPdfPagesToImageFiles = async (file: File, isAr: boolean): Promise<File[]> => {
  const data = new Uint8Array(await file.arrayBuffer());
  const pdf = await pdfjsLib.getDocument({ data }).promise;
  try {
    if (pdf.numPages > SCANNED_PDF_MAX_PAGES) {
      throw new Error(isAr
        ? `هذا الملف المصوّر فيه ${pdf.numPages} صفحة، والحد الأقصى ${SCANNED_PDF_MAX_PAGES} صفحة للملف المصوّر. قسّمه إلى ملفات أصغر وارفعها واحدًا واحدًا. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة.`
        : `This scanned file has ${pdf.numPages} pages; the limit for scanned files is ${SCANNED_PDF_MAX_PAGES}. Split it into smaller files. No questions were created and no attempt was used.`);
    }
    const files: File[] = [];
    for (let first = 1; first <= pdf.numPages; first += SCANNED_PDF_BATCH_PAGES) {
      const canvases: HTMLCanvasElement[] = [];
      for (let i = first; i <= Math.min(pdf.numPages, first + SCANNED_PDF_BATCH_PAGES - 1); i++) {
        const page = await pdf.getPage(i);
        const base = page.getViewport({ scale: 1 });
        const viewport = page.getViewport({ scale: Math.min(2, 1300 / base.width) });
        const canvas = document.createElement('canvas');
        canvas.width = Math.round(viewport.width);
        canvas.height = Math.round(viewport.height);
        const context = canvas.getContext('2d');
        if (!context) continue;
        await page.render({ canvasContext: context, viewport }).promise;
        canvases.push(canvas);
      }
      if (!canvases.length) continue;
      const out = document.createElement('canvas');
      out.width = Math.max(...canvases.map(c => c.width));
      out.height = canvases.reduce((sum, c) => sum + c.height, 0);
      const outContext = out.getContext('2d');
      if (!outContext) continue;
      outContext.fillStyle = '#fff';
      outContext.fillRect(0, 0, out.width, out.height);
      let y = 0;
      for (const c of canvases) { outContext.drawImage(c, 0, y); y += c.height; }
      const blob: Blob | null = await new Promise(resolve => out.toBlob(resolve, 'image/jpeg', 0.85));
      if (blob) files.push(new File([blob], `${file.name.replace(/\.pdf$/i, '')}-pages-${files.length + 1}.jpg`, { type: 'image/jpeg' }));
    }
    return files;
  } finally {
    await pdf.destroy?.();
  }
};

// PDFs with a good text layer can still carry figures (a labelled heart diagram, a chart with data). The text reader
// never sees those, so find the pages that really paint images and render them for the image reader.
const FIGURE_PAGES_MAX = 8;
const renderPdfFigurePagesToImageFiles = async (file: File): Promise<File[]> => {
  const data = new Uint8Array(await file.arrayBuffer());
  const pdf = await pdfjsLib.getDocument({ data }).promise;
  try {
    const ops = (pdfjsLib as any).OPS || {};
    const imageOps = new Set([ops.paintImageXObject, ops.paintInlineImageXObject, ops.paintJpegXObject, ops.paintImageMaskXObject].filter(Boolean));
    const figurePages: number[] = [];
    for (let i = 1; i <= Math.min(pdf.numPages, 40) && figurePages.length < FIGURE_PAGES_MAX; i++) {
      const page = await pdf.getPage(i);
      const list = await page.getOperatorList();
      if (list.fnArray.some((fn: number) => imageOps.has(fn))) figurePages.push(i);
    }
    const files: File[] = [];
    for (let at = 0; at < figurePages.length; at += 4) {
      const canvases: HTMLCanvasElement[] = [];
      for (const pageNumber of figurePages.slice(at, at + 4)) {
        const page = await pdf.getPage(pageNumber);
        const base = page.getViewport({ scale: 1 });
        const viewport = page.getViewport({ scale: Math.min(2, 1300 / base.width) });
        const canvas = document.createElement('canvas');
        canvas.width = Math.round(viewport.width);
        canvas.height = Math.round(viewport.height);
        const context = canvas.getContext('2d');
        if (!context) continue;
        await page.render({ canvasContext: context, viewport }).promise;
        canvases.push(canvas);
      }
      if (!canvases.length) continue;
      const out = document.createElement('canvas');
      out.width = Math.max(...canvases.map(c => c.width));
      out.height = canvases.reduce((sum, c) => sum + c.height, 0);
      const outContext = out.getContext('2d');
      if (!outContext) continue;
      outContext.fillStyle = '#fff';
      outContext.fillRect(0, 0, out.width, out.height);
      let y = 0;
      for (const c of canvases) { outContext.drawImage(c, 0, y); y += c.height; }
      const blob: Blob | null = await new Promise(resolve => out.toBlob(resolve, 'image/jpeg', 0.85));
      if (blob) files.push(new File([blob], `${file.name.replace(/\.pdf$/i, '')}-figures-${files.length + 1}.jpg`, { type: 'image/jpeg' }));
    }
    return files;
  } finally {
    await pdf.destroy?.();
  }
};

// Extracts either text or renders to canvas if it's a scanned page containing images
const extractHybridPagesFromPdf = async (
  file: File,
  onPageProgress: (pageIndex: number, totalPages: number, pageType: 'text' | 'image') => void
): Promise<HybridPagePart[]> => {
  const data = new Uint8Array(await file.arrayBuffer());
  const pdf = await pdfjsLib.getDocument({ data }).promise;
  const pages: HybridPagePart[] = [];
  try {
    for (let i = 1; i <= pdf.numPages; i++) {
      const page = await pdf.getPage(i);
      try {
        const textContent = await page.getTextContent();
        const pageText = pdfItemsToText(textContent.items as any[]);
        // If page contains less than 150 characters, it is most likely a scanned page or image
        if (pageText.length > 150 && !isUnreadableTextLayer(pageText)) {
          onPageProgress(i, pdf.numPages, 'text');
          pages.push({ pageNumber: i, type: 'text', text: pageText });
        } else {
          onPageProgress(i, pdf.numPages, 'image');
          const viewport = page.getViewport({ scale: 1.5 });
          const canvas = document.createElement('canvas');
          try {
            const context = canvas.getContext('2d');
            if (!context) throw new Error('فشل إنشاء سياق رسم ثنائي الأبعاد لقراءة الصور.');
            canvas.height = viewport.height;
            canvas.width = viewport.width;
            await page.render({ canvasContext: context, viewport }).promise;
            pages.push({ pageNumber: i, type: 'image', imageBase64: canvas.toDataURL('image/jpeg', 0.85) });
          } finally {
            canvas.width = 0;
            canvas.height = 0;
          }
        }
      } finally {
        page.cleanup();
      }
    }
  } finally {
    pdf.cleanup();
    await pdf.destroy();
  }
  return pages;
};

// Partitions PDF pages into small digestible portions to avoid model confusion
const partitionHybridPages = (pages: HybridPagePart[]): ExtractionPart[] => {
  const parts: ExtractionPart[] = [];
  let partId = 1;

  let currentTextPages: number[] = [];
  let currentTextContent = '';

  for (const page of pages) {
    if (page.type === 'image') {
      // Flush any digital text pages accumulated first
      if (currentTextPages.length > 0) {
        parts.push({
          partIndex: partId++,
          pages: [...currentTextPages],
          type: 'text',
          textContent: currentTextContent
        });
        currentTextPages = [];
        currentTextContent = '';
      }
      // Add the image page as a standalone high-precision OCR part
      parts.push({
        partIndex: partId++,
        pages: [page.pageNumber],
        type: 'image',
        imageBase64: page.imageBase64
      });
    } else {
      // Accumulate text pages
      currentTextPages.push(page.pageNumber);
      currentTextContent += `\n--- الصفحة ${page.pageNumber} ---\n${page.text || ''}`;

      // Split text pages into chunks of 3 max to protect token limit & reasoning quality
      if (currentTextPages.length >= 3) {
        parts.push({
          partIndex: partId++,
          pages: [...currentTextPages],
          type: 'text',
          textContent: currentTextContent
        });
        currentTextPages = [];
        currentTextContent = '';
      }
    }
  }

  // Flush any trailing text pages
  if (currentTextPages.length > 0) {
    parts.push({
      partIndex: partId++,
      pages: currentTextPages,
      type: 'text',
      textContent: currentTextContent
    });
  }

  return parts;
};

const cropBase64Image = (base64Str: string, box: number[]): Promise<string> => {
  return new Promise((resolve) => {
    if (!box || box.length !== 4) {
      resolve('');
      return;
    }
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      const canvas = document.createElement('canvas');
      const ctx = canvas.getContext('2d');
      if (!ctx) {
        resolve('');
        return;
      }
      const [ymin, xmin, ymax, xmax] = box;
      // safety constraint
      if (ymin >= ymax || xmin >= xmax || ymin < 0 || xmin < 0 || ymax > 1000 || xmax > 1000) {
        resolve('');
        return;
      }

      const x = (xmin / 1000) * img.width;
      const y = (ymin / 1000) * img.height;
      const w = ((xmax - xmin) / 1000) * img.width;
      const h = ((ymax - ymin) / 1000) * img.height;

      canvas.width = w;
      canvas.height = h;
      ctx.drawImage(img, x, y, w, h, 0, 0, w, h);
      resolve(canvas.toDataURL('image/jpeg', 0.85));
    };
    img.onerror = () => {
      console.warn('Failed to load image for cropping');
      resolve('');
    };
    img.src = base64Str;
  });
};

const COUNT_OPTIONS_WITH_AUTO = [
  { value: 0, label: 'كل الأسئلة المحتملة من الملف', labelEn: 'All possible questions from the file', sub: 'تغطية كاملة للمحتوى دون عدد ثابت', subEn: 'Full content coverage, no fixed count', icon: 'sparkles', highlight: true },
  { value: 3, label: '3 أسئلة', labelEn: '3 questions', sub: 'سريعة وخفيفة لتقييم خاطف', subEn: 'Quick and light, a fast check', icon: 'bolt' },
  { value: 5, label: '5 أسئلة', labelEn: '5 questions', sub: 'قياسية متوازنة وشاملة الكفاءة', subEn: 'Balanced standard set', icon: 'chart' },
  { value: 10, label: '10 أسئلة', labelEn: '10 questions', sub: 'متكاملة ومترابطة للموضوع', subEn: 'Connected set on the topic', icon: 'target' },
  { value: 20, label: '20 سؤالاً', labelEn: '20 questions', sub: 'مراجعة مكثفة للمعلومات', subEn: 'Intensive review of the material', icon: 'flame' },
  { value: 50, label: '50 سؤالاً', labelEn: '50 questions', sub: 'مراجعة شاملة لجزئيات الباب', subEn: 'Thorough review of the chapter', icon: 'book' },
  { value: 100, label: '100 سؤال', labelEn: '100 questions', sub: 'اختبار تجريبي كامل وموسع', subEn: 'Full, extended mock exam', icon: 'trophy' },
  { value: 200, label: '200 سؤال', labelEn: '200 questions', sub: 'بنك أسئلة واسع ومتشعب الفروع', subEn: 'Wide, branching question bank', icon: 'document' },
  { value: 300, label: '300 سؤال', labelEn: '300 questions', sub: 'بنك أسئلة ضخم ومغطي للفصل', subEn: 'Large bank covering the chapter', icon: 'brain' },
  { value: 500, label: '500 سؤال', labelEn: '500 questions', sub: 'الحد الأقصى للمستندات الضخمة', subEn: 'Maximum for huge documents', icon: 'sparkles' },
];

const COUNT_OPTIONS_NO_AUTO = [
  { value: 3, label: '3 أسئلة', labelEn: '3 questions', sub: 'سريعة وخفيفة لتقييم خاطف', subEn: 'Quick and light, a fast check', icon: 'bolt' },
  { value: 5, label: '5 أسئلة', labelEn: '5 questions', sub: 'قياسية متوازنة وشاملة الكفاءة', subEn: 'Balanced standard set', icon: 'chart' },
  { value: 10, label: '10 أسئلة', labelEn: '10 questions', sub: 'متكاملة ومترابطة للموضوع', subEn: 'Connected set on the topic', icon: 'target' },
  { value: 20, label: '20 سؤالاً', labelEn: '20 questions', sub: 'مراجعة مكثفة للمعلومات', subEn: 'Intensive review of the material', icon: 'flame' },
  { value: 50, label: '50 سؤالاً', labelEn: '50 questions', sub: 'مراجعة شاملة لجزئيات الباب', subEn: 'Thorough review of the chapter', icon: 'book' },
  { value: 100, label: '100 سؤال', labelEn: '100 questions', sub: 'اختبار تجريبي كامل وموسع', subEn: 'Full, extended mock exam', icon: 'trophy' },
  { value: 200, label: '200 سؤال', labelEn: '200 questions', sub: 'بنك أسئلة واسع ومتشعب الفروع', subEn: 'Wide, branching question bank', icon: 'document' },
  { value: 300, label: '300 سؤال', labelEn: '300 questions', sub: 'بنك أسئلة ضخم ومغطي للفصل', subEn: 'Large bank covering the chapter', icon: 'brain' },
  { value: 500, label: '500 سؤال', labelEn: '500 questions', sub: 'الحد الأقصى للمستندات الضخمة', subEn: 'Maximum for huge documents', icon: 'sparkles' },
];

type PreferredQuestionType = 'mcq' | 'tf' | 'essay';

function buildQuestionTypeInstruction(types: PreferredQuestionType[], isAr = true): string {
  const selected = types.length > 0 ? types : ['mcq' as PreferredQuestionType];
  const labels = selected.map(type => type === 'mcq' ? 'MCQ' : type === 'tf' ? 'True/False' : 'Essay');
  const machineTypes = selected.join(',');
  const distribution = selected.length > 1
    ? (isAr ? 'وزّع الأسئلة المختارة بين الأنواع المحددة توزيعاً متوازناً حسب ملاءمة المحتوى.' : 'Distribute the questions across the selected types in a balanced way according to the source content.')
    : '';
  return isAr
    ? `نوع الأسئلة المسموح فقط: ${labels.join(' + ')}. لا تستخدم أي نوع آخر. ${distribution}\n[QUESTION_TYPES_ALLOWED:${machineTypes}]`
    : `Allowed question types only: ${labels.join(' + ')}. Do not use any other type. ${distribution}\n[QUESTION_TYPES_ALLOWED:${machineTypes}]`;
}

/**
 * The worker's own words when a daily cap refused the run.
 *
 * A capped run used to end in two console.warns and a page that looked exactly like a file with no
 * questions in it. The worker already writes a sentence naming the limit and when it renews, so the
 * page says that sentence instead of swallowing it. Shown once per run: the same refusal reaches this
 * page through more than one fallback path.
 */
let lastDailyCapNotice = { text: '', at: 0 };
function surfaceDailyCap(error: unknown): void {
  const message = String((error as { message?: string } | null)?.message || '');
  if (!/الحد اليومي|استخدامات الملفات|حد استخدام الملفات|cosmo_daily_|daily (request|file)/i.test(message)) return;
  const now = Date.now();
  if (lastDailyCapNotice.text === message && now - lastDailyCapNotice.at < 60_000) return;
  lastDailyCapNotice = { text: message, at: now };
  showToast('error', message);
}

export default function QuizCreator({
  userId,
  userName,
  userEmail = '',
  onQuizCreated,
  quizToEdit = null,
  onCancelEdit,
  lang = 'ar',
  onOpenAuthModal,
  userPlan = 'Free',
  isAdmin = false
}: QuizCreatorProps) {
  const [searchParams] = useSearchParams();
  // Entering create from the dashboard is a fresh studio, always. A previous extraction is only
  // restored when the entry says so, which is what «كمّل من هنا» does. Before this, the draft was
  // restored on every mount, so a plain #/dashboard/create brought the old quiz back.
  const resumeRequested = (searchParams.get('resume') || '') === '1';
  const t = translations[lang];
  const isAr = lang === 'ar';
  const draftOwnerId = React.useMemo(() => getQuizCreatorDraftOwnerId(userId, lang), [userId, lang]);
  const [pendingExtractedDraft, setPendingExtractedDraft] = React.useState<ExtractedQuizDraft | null>(null);
  const [showResumeExtractedDraft, setShowResumeExtractedDraft] = React.useState(false);
  // Once the studio has been entered, the resume prompt has had its chance: it must never reappear
  // over the source cards when someone walks back from the editor. The link on step 1 is the only
  // way back to an old import after that.
  const [resumePromptAnswered, setResumePromptAnswered] = React.useState(false);
  // The resume prompt used to ask for a decision without showing anything. This opens the
  // extracted questions inside the prompt so the draft can be read before choosing.
  const [showExtractedDraftPreview, setShowExtractedDraftPreview] = React.useState(false);
  // One page per creation source: /create is only the chooser, and each
  // method (/create/extract-file, /create/text, ...) is its own page with no
  // mode switch inside it. The route is the source of truth; the panels below
  // are driven from it, and this component stays mounted across method
  // routes so going back to the chooser preserves the draft exactly.
  const routeMethod = quizToEdit ? null : resolveCreateMethod(searchParams, window.location);
  const routeMethodSlug = routeMethod?.slug ?? null;
  const [activeMode, setActiveMode] = React.useState<'manual' | 'ocr' | 'ai' | 'paste'>(routeMethod?.activeMode ?? 'manual');
  // Internal stage of the current page only: 1 = chooser, 2 = the method's
  // own setup (name + source), 3 = questions/editor review on that page.
  const [wizardStep, setWizardStep] = React.useState<1 | 2 | 3>(quizToEdit ? 3 : routeMethod ? (routeMethod.slug === 'manual' ? 3 : 2) : 1);
  const [sourceKind, setSourceKind] = React.useState<'file' | 'image' | 'manual' | null>(quizToEdit ? 'manual' : routeMethod?.sourceKind ?? null);
  // File/image methods render the dedicated file-process page head (file name
  // first, the page's single door, upload, count/settings, progress,
  // result/review). Back/cancel only navigate to the chooser — the draft
  // (file, name, settings and any landed questions) is preserved.
  const [filePageOpen, setFilePageOpen] = React.useState(Boolean(routeMethod?.isFilePage));
  const navigateCreate = React.useCallback((slug: CreateMethodSlug | null, extra?: Record<string, string>, replace = false) => {
    const basePath = resolveAppBasePath(window.location.pathname, window.location.hostname, import.meta.env.BASE_URL || '/');
    const params = new URLSearchParams(window.location.search);
    params.delete('tab');
    params.delete('method');
    params.delete('quizId');
    if (extra) {
      for (const [key, value] of Object.entries(extra)) {
        if (value) params.set(key, value);
        else params.delete(key);
      }
    }
    const query = params.toString();
    const target = `${basePath}${canonicalPathForCreateMethod(slug)}${query ? `?${query}` : ''}`;
    if (replace) window.history.replaceState(null, '', target);
    else window.history.pushState(null, '', target);
  }, []);
  const [fileResult, setFileResult] = React.useState<FileProcessResult | null>(null);
  // The door the current/last file run actually went through, so progress,
  // result and error copy can name it honestly even after the picker moves.
  const fileRunModeRef = React.useRef<FileProcessMode | null>(null);
  // Back/cancel from any method page: chooser only, draft untouched.
  const closeFilePage = React.useCallback(() => {
    navigateCreate(null);
  }, [navigateCreate]);
  const backToChooser = closeFilePage;
  // Whether there is anything to come back to, so the deliberate resume link only appears when it
  // leads somewhere. Read once: it must not resurrect a prompt by itself.
  const [hasResumableWork] = React.useState<boolean>(() => {
    try {
      return Boolean(loadExtractedQuizDraft(draftOwnerId)) || Boolean(getRememberedExtractionJobId());
    } catch {
      return false;
    }
  });
  const goToEditor = React.useCallback(() => {
    setActiveMode('manual');
    setWizardStep(3);
    setResumePromptAnswered(true);
  }, []);

  // A generic title gets one small call, started only after the questions are on screen. The answer
  // replaces the field only while the field still holds the exact title the run put there: a name he
  // typed, or edited, always wins and the late answer is dropped without a word.
  const fillGenericTitleAfterRun = React.useCallback((titleAtRun: string, rows: Array<{ text?: string }>) => {
    // A name he typed himself is never overwritten by the AI naming; only a
    // locked («ولّد الاسم بالذكاء الاصطناعي») or empty/generic name is filled.
    if (!aiNameLockedRef.current && titleAtRun.trim() && !isGenericExtractionTitle(titleAtRun)) return;
    const summaries = (rows || []).map(row => String(row?.text || '').trim()).filter(Boolean).slice(0, 12);
    if (!summaries.length) return;
    void requestQuizTitle(titleAtRun, summaries)
      .then(result => {
        const next = String(result?.title || '').trim();
        if (!result?.fromModel || !next) return;
        // The title call reads question stems, and a stem can carry the paper's own option line:
        // p2 came back titled "(b) 240 days" from exactly this path, which the extraction-side guard
        // never sees because this title arrives after the run. Same rule here, or the plain title stays.
        if (titleLooksLikeDocumentLine(next)) return;
        setTitle(current => (aiNameLockedRef.current || current === titleAtRun ? next : current));
        // The AI has named it; unlock so he can adjust the name by hand.
        if (aiNameLockedRef.current) setAiNameLocked(false);
      })
      .catch(() => {
        // No spinner, no flash, no message: the plain title simply stays.
      });
  }, []);

  // Dynamic free tier limits for non-premium accounts (3 uses each, reset daily)
  const [fileUses, setFileUses] = React.useState<number>(() => {
    const lastDate = localStorage.getItem('cosmo_limit_date');
    const today = new Date().toDateString();
    if (lastDate !== today) {
      localStorage.setItem('cosmo_limit_file_ocr', '3');
      localStorage.setItem('cosmo_limit_sentence_ai', '3');
      localStorage.setItem('cosmo_limit_book_paste', '3');
      localStorage.setItem('cosmo_limit_date', today);
      return 3;
    }
    const saved = localStorage.getItem('cosmo_limit_file_ocr');
    return saved !== null ? parseInt(saved, 10) : 3;
  });
  const [sentenceUses, setSentenceUses] = React.useState<number>(() => {
    const saved = localStorage.getItem('cosmo_limit_sentence_ai');
    return saved !== null ? parseInt(saved, 10) : 3;
  });
  const [bookUses, setBookUses] = React.useState<number>(() => {
    const saved = localStorage.getItem('cosmo_limit_book_paste');
    return saved !== null ? parseInt(saved, 10) : 3;
  });

  // A free attempt is spent when a run starts. If the run fails, give it back so a
  // provider error never costs the user an attempt.
  const refundFreeUse = (kind: 'file' | 'sentence' | 'book') => {
    if (userPlan === 'Gold' || userPlan === 'Diamond' || userPlan === 'Silver') return;
    const key = kind === 'file' ? 'cosmo_limit_file_ocr' : kind === 'sentence' ? 'cosmo_limit_sentence_ai' : 'cosmo_limit_book_paste';
    const current = parseInt(localStorage.getItem(key) || '0', 10) || 0;
    const next = Math.min(3, current + 1);
    localStorage.setItem(key, next.toString());
    if (kind === 'file') setFileUses(next);
    else if (kind === 'sentence') setSentenceUses(next);
    else setBookUses(next);
  };

  // Paywall overlay modal triggers
  const [showPaywallOcr, setShowPaywallOcr] = React.useState(false);
  const [showPaywallSentence, setShowPaywallSentence] = React.useState(false);
  const [showPaywallBook, setShowPaywallBook] = React.useState(false);

  // Helper to render uses indicators
  const renderUsesIndicator = (usesCount: number) => {
    if (userPlan === 'Silver') {
      return (
        <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full bg-[#007472]/10 dark:bg-[#2AC3BB]/10 border border-[#007472]/30 dark:border-[#2AC3BB]/30 text-xs font-black text-[#2AC3BB]">
          <span>{isAr ? 'باقتك الفضية: لحد 50 استخدام ملف في اليوم' : 'Silver plan: up to 50 file uses a day'}</span>
        </span>
      );
    }
    if (userPlan === 'Gold' || userPlan === 'Diamond') {
      return (
        <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full bg-emerald-500/10 border border-emerald-500/30 text-xs font-black text-emerald-400 shadow-[0_0_15px_rgba(16,185,129,0.25)] motion-safe:animate-pulse">
          <Star className="w-3 h-3 text-emerald-400 motion-safe:animate-spin" style={{ animationDuration: '3s' }} />
          <span>{isAr ? (userPlan === 'Gold' ? 'باقتك الذهبية: لحد 600 استخدام ملف في اليوم' : 'باقتك الماسية: لحد 1200 استخدام ملف في اليوم') : (userPlan === 'Gold' ? 'Gold plan: up to 600 file uses a day' : 'Diamond plan: up to 1200 file uses a day')}</span>
        </span>
      );
    }
    return (
      <span className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-black shadow-[0_0_15px_rgba(139,92,246,0.25)] ${
        usesCount > 0
          ? 'bg-[#007472]/10 dark:bg-[#2AC3BB]/10 border border-[#007472]/30 dark:border-[#2AC3BB]/30 text-[#2AC3BB]'
          : 'bg-rose-500/10 border border-rose-500/30 text-rose-400'
      }`}>
        <span className={`w-1.5 h-1.5 rounded-full ${usesCount > 0 ? 'bg-[#2AC3BB]' : 'bg-rose-400'} motion-safe:animate-ping`} />
        <span>{isAr ? `متبقي لديك ${usesCount} من المحاولات` : `${usesCount} attempts remaining`}</span>
      </span>
    );
  };

  // Helper to render paywall overlay
  const renderPaywallOverlay = (titleAr: string, titleEn: string) => {
    return (
      <OverlayPortal>
              <div className="fixed inset-0 z-[10000] flex items-center justify-center overflow-y-auto overscroll-contain bg-slate-950/95 p-4 backdrop-blur-xl animate-fade-in">

        <div className="my-auto flex w-full max-w-lg flex-col items-center justify-center space-y-5 rounded-[32px] border border-[#007472]/35 dark:border-[#2AC3BB]/35 bg-slate-950/95 p-6 text-center shadow-[0_0_50px_rgba(0,116,114,0.3)]">
        <div className="w-16 h-16 rounded-full bg-[#EE8361] flex items-center justify-center border border-white/15 shadow-[0_0_25px_rgba(42,195,187,0.4)] animate-pulse">
          <Star className="w-8 h-8 text-white" />
        </div>

        <div className="space-y-2">
          <h4 className="text-lg font-black text-white">
            {isAr ? `لقد نفدت محاولاتك المجانية لـ [${titleAr}]` : `Free attempts exhausted for [${titleEn}]`}
          </h4>
          <p className="text-xs text-slate-300 max-w-sm mx-auto leading-relaxed">
            {isAr
              ? 'المجاني له 3 استخدامات ملف في اليوم (استخراج أو توليد من ملف). رقّي باقتك عشان تزود الحد اليومي: الفضية 50 مرة في اليوم، والذهبية 600، والماسية 1200.'
              : 'Free includes 3 file uses a day (extraction or generation from a file). Upgrade to raise the daily limit: Silver 50 a day, Gold 600, Diamond 1200.'}
          </p>
        </div>

        <button
          onClick={() => {
            // Trigger switch to billing / subscription
            const billingTabBtn = document.querySelector('[data-tab-id="billing"]');
            if (billingTabBtn) {
              (billingTabBtn as HTMLElement).click();
            } else {
              window.location.hash = '#billing';
            }
          }}
          className="px-6 py-3 bg-gradient-to-r from-[#EE8361] via-[#007472] to-[#2AC3BB] text-white font-black text-xs rounded-xl hover:brightness-110 shadow-lg shadow-[#007472]/20 transition-all flex items-center gap-2 cursor-pointer border border-white/10"
        >
          <Crown className="w-4 h-4 text-amber-200" />
          <span>{isAr ? 'ترقية الاشتراك إلى الباقة الذهبية الآن' : 'Upgrade to Gold Plan Now'}</span>
        </button>
        </div>
      </div>
      </OverlayPortal>
    );
  };

  // Quiz information
  const [title, setTitle] = React.useState('');
  // «ولّد الاسم بالذكاء الاصطناعي»: while locked, the name field is disabled and the name is
  // produced from the questions after extraction/generation. Unlocking restores manual editing;
  // a manual name is never overwritten without this toggle.
  const [aiNameLocked, setAiNameLocked] = React.useState(false);
  const aiNameLockedRef = React.useRef(false);
  React.useEffect(() => { aiNameLockedRef.current = aiNameLocked; }, [aiNameLocked]);
  const [description, setDescription] = React.useState('');
  const [category, setCategory] = React.useState('عام');
  const [distributionRouting, setDistributionRouting] = React.useState<'public' | 'classroom' | 'community'>('public');
  const [classrooms, setClassrooms] = React.useState<any[]>([]);
  const [selectedClassroomId, setSelectedClassroomId] = React.useState<string>('');
  const [loadingClassrooms, setLoadingClassrooms] = React.useState(false);
  const [creatorName, setCreatorName] = React.useState(userName || 'صانع غامض');
  const [timeLimit, setTimeLimit] = React.useState<number>(0);
  const [essayGradingMode, setEssayGradingMode] = React.useState<'manual' | 'ai'>('manual');
  const [questions, setQuestions] = React.useState<Question[]>([
    {
      id: 'q-initial-0',
      type: 'mcq',
      text: '',
      options: ['', '', '', ''],
      correctIndex: 0,
      explanation: ''
    }
  ]);

  // Manual/import pages have no generation run to name the quiz, so a locked
  // name is produced from the questions already written/imported. A typed
  // name is never touched: this only fires while the lock is on.
  const aiNameManualFiredRef = React.useRef('');
  React.useEffect(() => {
    if (!aiNameLocked || routeMethodSlug !== 'manual') return;
    const stems = questions.map(q => String(q.text || '').trim()).filter(Boolean);
    if (!stems.length) return;
    const key = stems.slice(0, 12).join('|');
    if (aiNameManualFiredRef.current === key) return;
    const timer = window.setTimeout(() => {
      aiNameManualFiredRef.current = key;
      fillGenericTitleAfterRun('', questions);
    }, 1200);
    return () => window.clearTimeout(timer);
  }, [aiNameLocked, routeMethodSlug, questions, fillGenericTitleAfterRun]);

  React.useEffect(() => {
    const fetchClassrooms = async () => {
      setLoadingClassrooms(true);
      try {
        const { data, error } = await supabase.from('classrooms').select('id, name, code, created_by, creator_name');
        if (!error && data) setClassrooms(data);
      } catch (err) {
        console.error('Error fetching classrooms in QuizCreator:', err);
      } finally {
        setLoadingClassrooms(false);
      }
    };
    fetchClassrooms();
  }, []);

  React.useEffect(() => {
    const paramClassroomId = searchParams.get('classroomId');
    if (paramClassroomId) {
      setDistributionRouting('classroom');
      setSelectedClassroomId(paramClassroomId);
    }
  }, [searchParams]);

  const [newCustomCategory, setNewCustomCategory] = React.useState('');
  const [showCustomCategoryInput, setShowCustomCategoryInput] = React.useState(false);
  const [availableCategories, setAvailableCategories] = React.useState<string[]>([
    'عام',
    'علوم',
    'رياضيات',
    'تاريخ',
    'جغرافيا',
    'لغات',
    'ذكاء اصطناعي'
  ]);

  React.useEffect(() => {
    const fetchExistingCategories = async () => {
      try {
        const quizList = await getQuizzes();
        const cats = new Set<string>([
          'عام',
          'علوم',
          'رياضيات',
          'تاريخ',
          'جغرافيا',
          'لغات',
          'ذكاء اصطناعي'
        ]);
        quizList.forEach((q: any) => {
          if (q.category && q.category.trim()) {
            cats.add(q.category.trim());
          }
        });
        setAvailableCategories(Array.from(cats));
      } catch (err) {
        console.error('Error compiling categories:', err);
      }
    };
    fetchExistingCategories();
  }, [quizToEdit]);
  const [postExtractionSolvePending, setPostExtractionSolvePending] = React.useState(false);

  // Persistence: auto-restore the ordinary editor draft under the current owner's key.
  React.useEffect(() => {
    if (quizToEdit) return;
    try {
      const savedDraft = localStorage.getItem(getQuizCreatorDraftKey(draftOwnerId));
      if (savedDraft) {
        const parsed = JSON.parse(savedDraft);
        if (parsed.questions && parsed.questions.length > 0 && (parsed.title || parsed.questions[0].text)) {
          if (parsed.title) setTitle(parsed.title);
          if (parsed.description) setDescription(parsed.description);
          if (parsed.category) setCategory(parsed.category);
          if (typeof parsed.timeLimit === 'number') setTimeLimit(parsed.timeLimit);
          if (parsed.essayGradingMode) setEssayGradingMode(parsed.essayGradingMode);
          setQuestions(parsed.questions);
        }
      }
    } catch (error) { console.debug('Handled non-fatal exception:', error); }
  }, [draftOwnerId, quizToEdit]);

  // Auto-save ordinary editor changes under the same owner-specific key.
  React.useEffect(() => {
    if (quizToEdit) return;
    try {
      const draftKey = getQuizCreatorDraftKey(draftOwnerId);
      // An extracted quiz must not leak into the ordinary draft channel while
      // answer verification is still pending or has failed.
      if (postExtractionSolvePending) return;
      const hasContent = title.trim() || questions.some(q => q.text.trim());
      if (hasContent) {
        localStorage.setItem(draftKey, JSON.stringify({
          title,
          description,
          category,
          timeLimit,
          essayGradingMode,
          questions,
          savedAt: Date.now()
        }));
      }
    } catch (error) { console.debug('Handled non-fatal exception:', error); }
  }, [title, description, category, timeLimit, essayGradingMode, questions, draftOwnerId, quizToEdit, postExtractionSolvePending]);

  // Extracted drafts are separate from ordinary editor drafts and are surfaced
  // as an explicit continuation choice when the creator is opened again.
  React.useEffect(() => {
    if (quizToEdit || !resumeRequested) {
      setPendingExtractedDraft(null);
      setShowResumeExtractedDraft(false);
      return;
    }
    const savedExtractedDraft = loadExtractedQuizDraft(draftOwnerId);
    setPendingExtractedDraft(savedExtractedDraft);
    setShowResumeExtractedDraft(Boolean(savedExtractedDraft));
  }, [draftOwnerId, quizToEdit, resumeRequested]);

  // Pasted Text States
  const [pastedText, setPastedText] = React.useState('');
  const [pasteCount, setPasteCount] = React.useState(5);
  const [isGeneratingPaste, setIsGeneratingPaste] = React.useState(false);
  const [pasteError, setPasteError] = React.useState<string | null>(null);

  // Image Upload / OCR / PDF States
  const [uploadedFile, setUploadedFile] = React.useState<File | null>(null);
  const [uploadedFilePreview, setUploadedFilePreview] = React.useState<string | null>(null);
  const [extractedSourcePreview, setExtractedSourcePreview] = React.useState<{ url: string; name: string } | null>(null);
  const [fileType, setFileType] = React.useState<'image' | 'pdf' | 'document' | null>(null);
  // File extraction is intentionally lossless: extract every eligible question
  // from the document instead of asking the model to stop at a fixed count.
  const [pdfCount, setPdfCount] = React.useState(0);

  const [isProcessingOcr, setIsProcessingOcr] = React.useState(false);
  const [ocrError, setOcrError] = React.useState<string | null>(null);
  const [manualSolveOnlyNotice, setManualSolveOnlyNotice] = React.useState<string | null>(null);
  const [isManuallyConfirmingAnswers, setIsManuallyConfirmingAnswers] = React.useState(false);
  const [ocrProgress, setOcrProgress] = React.useState<{
    stage: 'analyzing' | 'extracting' | 'generating' | 'solving' | 'compiling' | 'saving';
    current: number;
    total: number;
    percentage?: number;
    message: string;
  } | null>(null);
  const [verifiedQuestionsCount, setVerifiedQuestionsCount] = React.useState<number | null>(null);

  // Google Drive state
  const [gdriveAccount, setGdriveAccount] = React.useState<string | null>(() => {
    if (!userId) return null;
    try {
      return localStorage.getItem(`gdrive_account_${userId}`);
    } catch (_) { return null; }
  });

  const [isDrivePickerOpen, setIsDrivePickerOpen] = React.useState(false);
  const [isDownloadingFromDrive, setIsDownloadingFromDrive] = React.useState(false);
  const [downloadProgress, setDownloadProgress] = React.useState(0);
  const [searchDriveQuery, setSearchDriveQuery] = React.useState('');
  const [selectedDriveFile, setSelectedDriveFile] = React.useState<any | null>(null);

  // File Chat Prompt & Batch rendering states
  const [fileCustomPrompt, setFileCustomPrompt] = React.useState('');
  const [fileGuidance, setFileGuidance] = React.useState('');
  const [fileGuidanceMessages, setFileGuidanceMessages] = React.useState<{ role: 'user' | 'assistant'; text: string }[]>([]);
  const [isGuidingFile, setIsGuidingFile] = React.useState(false);
  const [fileGuidanceError, setFileGuidanceError] = React.useState<string | null>(null);
  const extractedAttachmentRef = React.useRef<AiChatAttachment | null>(null);
  // Keep the latest verified/partially verified state if a later recovery request fails.
  const lastSolvedQuestionsRef = React.useRef<Question[]>([]);
  const previewOpenedRef = React.useRef(false);
  const extractedDraftActiveRef = React.useRef(false);
  const extractedDraftMetaRef = React.useRef<{ fileName: string; fileType: 'image' | 'pdf' | 'document' } | null>(null);
  const [ocrBatches, setOcrBatches] = React.useState<{
    id: number;
    nameAr: string;
    nameEn: string;
    questionsCount: number;
    status: 'pending' | 'loading' | 'success' | 'error';
    errorMsg?: string;
  }[]>([]);
  const [activeBatchId, setActiveBatchId] = React.useState<number | null>(null);
  const [extractionMode, setExtractionMode] = React.useState<'literal' | 'generate'>(routeMethod?.extractionMode ?? 'literal');

  // AI Prompt/Topic state
  const [aiTopic, setAiTopic] = React.useState('');
  const [aiCount, setAiCount] = React.useState(5);
  // Every type the file contains is kept by default. The chips narrow the run when someone wants
  // one type; they are not the thing that decides whether his essay and true/false questions survive.
  const [preferredQuestionTypes, setPreferredQuestionTypes] = React.useState<PreferredQuestionType[]>(['mcq', 'tf', 'essay']);
  const [isGeneratingAi, setIsGeneratingAi] = React.useState(false);
  const [aiError, setAiError] = React.useState<string | null>(null);

  // Progress simulation
  const [simulatedCount, setSimulatedCount] = React.useState(0);
  const [targetCount, setTargetCount] = React.useState(5);
  const [isSimulatingProgress, setIsSimulatingProgress] = React.useState(false);

  // Saving state
  const [isSaving, setIsSaving] = React.useState(false);
  const [saveError, setSaveError] = React.useState<string | null>(null);
  const [previewDraft, setPreviewDraft] = React.useState<{ title: string; description: string; questions: Question[] } | null>(null);
  // Keep this Hook with the component's stable state initialization. It used
  // to live near the render tail, making it easy for future conditional paths
  // to trigger React error #310 (a changed Hook order).
  const [showIncompleteQuestions, setShowIncompleteQuestions] = React.useState(false);

  // Drag over states for file uploads
  const [dragActive, setDragActive] = React.useState(false);

  // The route drives the page. Switching method routes (chooser card, back
  // button, browser back/forward, a direct link) re-points the panels at
  // that method only; nothing about the draft — file, name, settings,
  // questions — is cleared by moving between pages.
  const appliedRouteSlugRef = React.useRef<string | null | undefined>(undefined);
  React.useEffect(() => {
    if (quizToEdit) return;
    if (appliedRouteSlugRef.current === routeMethodSlug) return;
    const firstApply = appliedRouteSlugRef.current === undefined;
    appliedRouteSlugRef.current = routeMethodSlug;
    if (!routeMethod) {
      // Chooser: list the methods only. A legacy home-page hint or a typed
      // topic from the landing page still lands on its method page, once.
      if (firstApply) {
        try {
          const requested = localStorage.getItem('quizspace_create_mode');
          localStorage.removeItem('quizspace_create_mode');
          const mapped = createMethodForLegacyMode(requested);
          if (mapped) {
            navigateCreate(mapped, {}, true);
            return;
          }
          const prefillTopic = localStorage.getItem('quiz_prefill_topic');
          if (prefillTopic?.trim()) {
            localStorage.removeItem('quiz_prefill_topic');
            setAiTopic(prefillTopic.trim());
            navigateCreate('topic', {}, true);
            return;
          }
        } catch (_) { /* storage blocked: stay on the chooser */ }
      }
      setFilePageOpen(false);
      setSourceKind(null);
      setWizardStep(1);
      return;
    }
    setSourceKind(routeMethod.sourceKind);
    if (routeMethod.isFilePage) {
      // The door is fixed by the route: extraction pages never generate and
      // generation pages never extract, and there is no switch to flip.
      if (routeMethod.extractionMode) setExtractionMode(routeMethod.extractionMode);
      setFilePageOpen(true);
      if (fileResult && fileResult.mode === routeMethod.extractionMode) {
        // A landed result reopens as its review on the same page.
        setActiveMode('manual');
        setWizardStep(3);
      } else {
        setActiveMode('ocr');
        setWizardStep(2);
      }
      return;
    }
    setFilePageOpen(false);
    setActiveMode(routeMethod.activeMode);
    setWizardStep(routeMethod.slug === 'manual' ? 3 : 2);
    // fileResult is read for the reopen-as-review case only; re-running this
    // effect when a result lands would yank the page back to setup.
  }, [routeMethodSlug, quizToEdit, navigateCreate]);

  // New batching generator hook
  const {
    generateAndSaveQuiz,
    isGenerating,
    generationProgress,
    generationError,
    resetGeneration,
    duplicatesRemoved,
    clearDuplicatesNotice,
  } = useQuizGenerator();

  // A generated set that repeated a question used to come back quietly short.
  // Say it plainly instead, with the count that was collapsed.
  React.useEffect(() => {
    if (!duplicatesRemoved) return;
    showToast(
      'info',
      isAr
        ? `أزال التوليد ${duplicatesRemoved} سؤالاً مكرراً من النتيجة، فلن يتكرر السؤال في الاختبار.`
        : `Generation repeated ${duplicatesRemoved} question(s). They were removed, so the quiz has no repeats.`,
    );
    clearDuplicatesNotice();
  }, [duplicatesRemoved, isAr, clearDuplicatesNotice]);
  const [generationCoverage, setGenerationCoverage] = React.useState<GenerationCoverage | null>(null);
  React.useEffect(() => {
    const handleCoverage = (event: Event) => {
      const detail = (event as CustomEvent<GenerationCoverage>).detail;
      if (detail) setGenerationCoverage(detail);
    };
    const clearCoverage = () => setGenerationCoverage(null);
    window.addEventListener('quizspace:generation-coverage', handleCoverage);
    window.addEventListener('quizspace:generation-coverage-clear', clearCoverage);
    return () => {
      window.removeEventListener('quizspace:generation-coverage', handleCoverage);
      window.removeEventListener('quizspace:generation-coverage-clear', clearCoverage);
    };
  }, []);

  // The editor owns the count, and only the editor. Whatever path filled it, and whatever the run
  // claimed it returned, this effect publishes the number of questions the editor is actually
  // holding, so the banner cannot describe a different set from the one on screen. The parts-read
  // figures still come from the run, because the editor does not know how many parts were read.
  const lastPublishedCoverage = React.useRef<GenerationCoverage | null>(null);
  React.useEffect(() => {
    if (!generationCoverage) {
      lastPublishedCoverage.current = null;
      return;
    }
    const last = lastPublishedCoverage.current;
    // Our own echo: the subscription just handed back what this effect published.
    if (last && last === generationCoverage && last.questionsReturned === questions.length) return;
    const next = { ...generationCoverage, questionsReturned: questions.length };
    lastPublishedCoverage.current = next;
    publishGenerationCoverage(next);
  }, [generationCoverage, questions.length]);

  const hasCheckedPendingExtractionJob = React.useRef(false);

  // Synchronize extraction progress without overwriting the separate
  // post-extraction answer-verification phase. The extraction job can report
  // a final `current` value with `total: 0`; forwarding that stale snapshot
  // would render misleading progress such as 360 / 0 while verification is
  // actually running with its own correct total.
  React.useEffect(() => {
    if (generationProgress && activeMode === 'ocr' && !postExtractionSolvePending) {
      setOcrProgress({
        stage: generationProgress.stage === 'scanning' ? 'analyzing' : generationProgress.stage === 'saving' ? 'compiling' : generationProgress.stage === 'solving' ? 'solving' : generationProgress.stage === 'generating' ? 'generating' : generationProgress.stage === 'analyzing' ? 'analyzing' : 'extracting',
        current: generationProgress.current,
        total: generationProgress.total,
        percentage: generationProgress.percentage,
        message: generationProgress.message,
      });
      return;
    }

    // The extraction hook can finish before the separate answer-verification
    // phase. Keep the user-facing status alive until that phase and its save
    // operation have fully settled instead of flashing an empty editor.
    if (!postExtractionSolvePending && !isProcessingOcr) {
      setOcrProgress(null);
    }
  }, [generationProgress, activeMode, postExtractionSolvePending, isProcessingOcr]);

  // Work running on the server right now, whoever started it: this page, another tab, or the app. His
  // sentence was «لما افتح الاستخراج الاقيه لسه بيستخرج»; the remembered id only covers a job this
  // browser started, so the page asks the endpoint the banner already asks and shows what it finds.
  const [activeExtractionJobs, setActiveExtractionJobs] = React.useState<ExtractionJob[]>([]);
  React.useEffect(() => {
    if (!userId || quizToEdit) return undefined;
    let cancelled = false;
    void (async () => {
      try {
        const jobs = await listActiveExtractionJobs();
        if (cancelled) return;
        setActiveExtractionJobs(jobs.filter(job => job.status === 'pending' || job.status === 'processing' || job.status === 'paused'));
      } catch {
        // A quiet page is the right failure: the banner already reports extraction trouble.
      }
    })();
    return () => { cancelled = true; };
  }, [userId, quizToEdit]);

  React.useEffect(() => {
    const jobId = getRememberedExtractionJobId();
    if (!jobId || !resumeRequested || hasCheckedPendingExtractionJob.current || !userId || quizToEdit) return;
    hasCheckedPendingExtractionJob.current = true;
    let cancelled = false;

    const resumePendingExtraction = async () => {
      // A resumed file job lands back on the dedicated file page, where its
      // progress and result/review belong.
      fileRunModeRef.current = null;
      setActiveMode('ocr');
      setWizardStep(2);
      setFilePageOpen(true);
      setIsProcessingOcr(true);
      setOcrError(null);
      setOcrProgress({
        stage: 'analyzing',
        current: 0,
        total: 1,
        percentage: 0,
        message: isAr ? 'تم العثور على ملف قيد المعالجة، جارٍ استئناف التقدم...' : 'A pending document was found. Resuming its progress…',
      });
      try {
        const result = await generateAndSaveQuiz({
          type: 'file_direct',
          existingJobId: jobId,
          totalQuestions: pdfCount,
          userId,
          creatorName,
          category: 'عام',
          persist: false,
        });
        if (cancelled) return;
        await prepareAndSolveExtractedQuiz(result);
        setIsProcessingOcr(false);
        setOcrProgress(null);
      } catch (error: any) {
        clearRememberedExtractionJobId(jobId);
        if (cancelled) return;
        setOcrError(fileProcessErrorMessage(null, error?.message, isAr));
        setIsProcessingOcr(false);
        setOcrProgress(null);
      }
    };

    void resumePendingExtraction();
    return () => { cancelled = true; };
  }, [creatorName, generateAndSaveQuiz, isAr, pdfCount, quizToEdit, resumeRequested, userId]);

  const renderErrorMsg = (errorStr: string | null) => {
    if (!errorStr) return null;
    const needsLogin = errorStr.includes('يجب تسجيل الدخول') || errorStr.includes('تسجيل الدخول') || errorStr.toLowerCase().includes('login');
    const isGenerationError = !needsLogin && (
      errorStr.includes('Unable to reach') || errorStr.includes('AI service failed') ||
      errorStr.includes('فشل') || errorStr.includes('failed') || errorStr.includes('Error')
    );

    return (
      <div className="p-4 rounded-xl bg-red-50 dark:bg-red-950/20 text-red-700 dark:text-red-400 text-xs font-medium flex flex-col sm:flex-row items-center justify-between gap-3 text-right w-full" dir="rtl">
        <div className="flex-1">
          {errorStr}
        </div>
        <div className="flex items-center gap-2 shrink-0">
          {isGenerationError && (
            <button
              type="button"
              onClick={() => {
                // Retry the last action
                if (aiError === errorStr) {
                  handleGenerateAiQuiz();
                } else if (pasteError === errorStr) {
                  handleGenerateFromPastedText();
                } else if (ocrError === errorStr) {
                  if (extractedAttachmentRef.current && questions.some(question => question.text.trim())) {
                    void retryPostExtractionSolve();
                  } else if (uploadedFile) {
                    void handleProcessDocument();
                  } else {
                    setOcrError(isAr ? 'أعد رفع ملف المصدر أولًا حتى يمكن إعادة التحقق من الإجابات.' : 'Re-upload the source file before retrying answer verification.');
                  }
                }
              }}
              className="px-4 py-2 bg-[#007472] hover:bg-[#005e5c] text-white rounded-xl text-xs font-black transition-all shadow-md shadow-[#007472]/10 hover:-translate-y-0.5 active:translate-y-0 cursor-pointer flex items-center gap-1.5"
            >
              <span>{isAr ? ' حاول مرة أخرى' : ' Retry'}</span>
            </button>
          )}
          {needsLogin && onOpenAuthModal && (
            <button
              type="button"
              onClick={() => onOpenAuthModal('login')}
              className="px-4 py-2 bg-red-600 hover:bg-red-700 text-white rounded-xl text-xs font-black transition-all shadow-md shadow-red-600/10 hover:-translate-y-0.5 active:translate-y-0 cursor-pointer flex items-center gap-1.5"
            >
              <span>{isAr ? 'تسجيل الدخول الآن ' : 'Log In Now '}</span>
            </button>
          )}
        </div>
      </div>
    );
  };

  // Load editable answer keys through the owner-checked RPC. Public quiz
  // listings intentionally contain sanitized questions after the Phase 2 cutover.
  React.useEffect(() => {
    if (!quizToEdit) return;
    let active = true;

    const loadOwnedQuiz = async () => {
      setTitle(quizToEdit.title || '');
      setDescription(quizToEdit.description || '');
      setTimeLimit(quizToEdit.timeLimit || 0);
      setEssayGradingMode(quizToEdit.essayGradingMode || 'manual');
      setCreatorName(quizToEdit.creatorName || userName);
      setCategory(quizToEdit.category || 'عام');
      if (quizToEdit.distributionRouting) setDistributionRouting(quizToEdit.distributionRouting);
      if (quizToEdit.classroomId) setSelectedClassroomId(quizToEdit.classroomId);
      goToEditor();
      setSaveError(null);

      try {
        const ownedQuiz = await getOwnedQuizWithAnswers(quizToEdit.id);
        if (!active) return;
        setTitle(ownedQuiz.title || '');
        setDescription(ownedQuiz.description || '');
        setTimeLimit(ownedQuiz.timeLimit || 0);
        setEssayGradingMode(ownedQuiz.essayGradingMode || 'manual');
        setCreatorName(ownedQuiz.creatorName || userName);
        setCategory(ownedQuiz.category || 'عام');
        setQuestions(Array.isArray(ownedQuiz.questions) ? ownedQuiz.questions : []);
        if (ownedQuiz.distributionRouting) setDistributionRouting(ownedQuiz.distributionRouting);
        if (ownedQuiz.classroomId) setSelectedClassroomId(ownedQuiz.classroomId);
      } catch (error) {
        if (!active) return;
        console.error('Unable to load private quiz answer keys for editing:', error);
        setSaveError(isAr
          ? 'تعذر تحميل مفتاح الإجابات الخاص بهذا الاختبار. لم يتم فتح المحرر ببيانات ناقصة.'
          : 'The private answer key could not be loaded. The editor was not opened with incomplete data.');
      }
    };

    void loadOwnedQuiz();
    return () => { active = false; };
  }, [quizToEdit, userName, isAr]);

  // Simulate progress
  React.useEffect(() => {
    let interval: ReturnType<typeof setInterval>;
    if (isSimulatingProgress) {
      interval = setInterval(() => {
        setSimulatedCount((prev) => {
          if (prev < targetCount - 1) {
            // Speed up initially, slow down closer to target
            const increment = Math.max(1, Math.floor((targetCount - prev) / 10));
            return prev + increment;
          }
          return prev;
        });
      }, 800);
    }
    return () => clearInterval(interval);
  }, [isSimulatingProgress, targetCount]);

  // Image base64 conversion helper
  const convertToBase64 = (file: File): Promise<string> => {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.readAsDataURL(file);
      reader.onload = () => resolve(reader.result as string);
      reader.onerror = (error) => reject(error);
    });
  };

  // Keep question illustrations small enough for mobile Safari and drafts.
  // Storing the original camera image as a multi-megabyte data URL can leave
  // the preview looking stuck and makes the later storage upload unnecessarily
  // expensive.
  const prepareQuestionImage = async (file: File): Promise<string> => {
    if (!file.type.startsWith('image/')) throw new Error('unsupported-image');
    const sourceUrl = URL.createObjectURL(file);
    try {
      const image = await new Promise<HTMLImageElement>((resolve, reject) => {
        const element = new Image();
        element.onload = () => resolve(element);
        element.onerror = () => reject(new Error('invalid-image'));
        element.src = sourceUrl;
      });
      const width = image.naturalWidth || image.width;
      const height = image.naturalHeight || image.height;
      const scale = Math.min(1, 1600 / Math.max(width, height));
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(width * scale));
      canvas.height = Math.max(1, Math.round(height * scale));
      const context = canvas.getContext('2d');
      if (!context) throw new Error('canvas-unavailable');
      context.drawImage(image, 0, 0, canvas.width, canvas.height);
      const webp = canvas.toDataURL('image/webp', 0.82);
      return webp.startsWith('data:image/webp') ? webp : canvas.toDataURL('image/jpeg', 0.82);
    } finally {
      URL.revokeObjectURL(sourceUrl);
    }
  };

  const handleGuideFile = async () => {
    if (!uploadedFile || isGuidingFile) return;
    if (userPlan === 'Free') {
      setFileGuidanceError(isAr ? 'الدردشة التوجيهية مع الملف متاحة للمشتركين. يمكنك استخدام تعليمات الاستخراج مباشرة.' : 'Guided file chat is available to members. You can still use the extraction instructions directly.');
      return;
    }
    if (fileType !== 'image' && fileType !== 'pdf') {
      setFileGuidanceError(isAr ? 'الدردشة التوجيهية تدعم الصور وPDF حاليًا. ملف Office سيُعالج مباشرة من مسار الاستخراج.' : 'Guided chat currently supports images and PDF files. Office files continue through the extraction flow.');
      return;
    }
    if (uploadedFile.size > 10 * 1024 * 1024) {
      setFileGuidanceError(isAr ? 'الدردشة التوجيهية تدعم ملفات حتى 10 ميجابايت. سيستمر استخراج الملف مباشرة.' : 'Guided chat supports files up to 10 MB. Direct extraction will continue to work.');
      return;
    }

    setIsGuidingFile(true);
    setFileGuidanceError(null);
    setFileGuidance('');
    try {
      const dataUrl = await convertToBase64(uploadedFile);
      const comma = dataUrl.indexOf(',');
      if (comma < 0) throw new Error('تعذر قراءة محتوى الملف.');
      const attachment: AiChatAttachment = {
        data: dataUrl.slice(comma + 1),
        mimeType: uploadedFile.type || (fileType === 'image' ? 'image/png' : 'application/pdf'),
        name: uploadedFile.name,
        kind: fileType === 'image' ? 'image' : 'file',
      };
      const prompt = fileCustomPrompt.trim() || (isAr
        ? 'اقرأ هذا الملف وافهم محتواه. لخّص موضوعه، حدّد نوع الأسئلة أو المعلومات الموجودة، واقترح بدقة كيف ينبغي استخراج الاختبار منه. لا تخمّن أي معلومات غير موجودة.'
        : 'Read and understand this file. Summarize its content, identify the question or information structure, and recommend exactly how the quiz should be extracted from it. Do not invent information.');
      const { text } = await askAIStream(
        prompt,
        {
          history: fileGuidanceMessages.slice(-4).map(message => ({ role: message.role === 'assistant' ? 'model' as const : 'user' as const, text: message.text })),
          attachment,
          currentPage: 'quiz-creator-file-guidance',
          siteStatus: 'QuizSpace يعمل بشكل طبيعي',
          systemInstruction: isAr
            ? 'أنت مساعد توجيهي داخل منشئ الاختبارات. افهم الملف المرفق أولًا، ثم اشرح للمستخدم ما وجدته وما الذي ستفعله عملية الاستخراج. كن مختصرًا ودقيقًا، ولا تكتب أسئلة كاملة إلا إذا طلب المستخدم ذلك.'
            : 'You are a guidance assistant inside a quiz creator. Understand the attached file first, then explain what you found and what the extraction will do. Be concise and accurate; do not write full questions unless requested.',
        },
        (_delta, fullText) => setFileGuidance(fullText),
      );
      const answer = text.trim();
      setFileGuidanceMessages(prev => [...prev, { role: 'user', text: prompt }, { role: 'assistant', text: answer }]);
      setFileGuidance('');
    } catch (error: any) {
      console.error('Guided file chat failed', error);
      setFileGuidanceError(error?.message || (isAr ? 'تعذر تشغيل الدردشة التوجيهية مع الملف.' : 'Unable to start guided file chat.'));
    } finally {
      setIsGuidingFile(false);
    }
  };

  const solveExtractedQuiz = async (draftQuestions: Question[], sourceText = ''): Promise<Question[]> => {
    const attachment = extractedAttachmentRef.current;
    if (!attachment) {
      throw new Error('لا يمكن تشغيل مرحلة حل الاختبار بعد الاستخراج بدون الملف الأصلي. أعد رفع الملف للمراجعة الآمنة.');
    }
    if (!attachment.data && uploadedFile) {
      const dataUrl = await convertToBase64(uploadedFile);
      const comma = dataUrl.indexOf(',');
      if (comma >= 0) attachment.data = dataUrl.slice(comma + 1);
    }
    // The worker can now read PDF, DOC/DOCX, text, and image attachments.
    // Do not reject Office documents here: they need the same source-grounded
    // answer review as PDFs, not a forced manual-solving fallback.

    const solvedQuestions = draftQuestions.map(question => {
      const next = { ...question };
      if (next.type !== 'essay' && next.correctIndex >= 0 && next.correctIndex < next.options.length) {
        next.correctAnswer = next.options[next.correctIndex];
      }
      return next;
    });
    lastSolvedQuestionsRef.current = solvedQuestions.map(question => ({ ...question, options: [...question.options] }));
    const unresolvedObjectiveCount = getInvalidQuizQuestions(solvedQuestions).length;
    if (unresolvedObjectiveCount === 0) {
      setVerifiedQuestionsCount(solvedQuestions.length);
      setOcrProgress(prev => prev ? {
        ...prev,
        stage: 'solving',
        current: solvedQuestions.length,
        total: solvedQuestions.length,
        percentage: 100,
        message: 'اكتملت الإجابات الموجودة في الاستخراج، دون استدعاء مزود خارجي إضافي.',
      } : prev);
      return solvedQuestions;
    }
    const normalizedSourceText = sourceText.replace(/\s+/g, ' ').trim();
    const answerKeyMarker = /(?:answer\s*key|مفتاح\s*(?:الإجابة|الإجابات)|نموذج\s+الإجابة)/i;
    const answerKeyStart = normalizedSourceText.search(answerKeyMarker);
    const sourceContext = answerKeyStart >= 0
      ? [
          normalizedSourceText.slice(0, Math.min(answerKeyStart, 6_500)),
          normalizedSourceText.slice(answerKeyStart, answerKeyStart + 6_500),
        ].filter(Boolean).join('\n... [تم اختصار متن المصدر مع إبقاء مفتاح الإجابة] ...\n')
      : normalizedSourceText.length > 4_000
        ? `${normalizedSourceText.slice(0, 2_000)}\n... [تم اختصار منتصف المصدر] ...\n${normalizedSourceText.slice(-2_000)}`
        : normalizedSourceText;
    // Keep each request small and deliberately limit concurrency. Large files
    // can produce hundreds of questions; five simultaneous answer-review calls
    // overload providers and make the whole solve stage fail at 0/N.
    const batchSize = 3;
    const maxConcurrentBatches = 2;
    // A third bounded attempt is useful for transient provider overloads while
    // still preventing an individual batch from hanging indefinitely.
    const maxSolveAttempts = 3;
    const waitBeforeRetry = (attempt: number) => new Promise<void>(resolve => {
      globalThis.setTimeout(resolve, 1_000 * attempt);
    });
    const total = solvedQuestions.length;
    const batches = Array.from({ length: Math.ceil(total / batchSize) }, (_, batchNumber) => {
      const offset = batchNumber * batchSize;
      return { offset, questions: solvedQuestions.slice(offset, offset + batchSize) };
    });

    const solveBatch = async (batch: { offset: number; questions: Question[] }): Promise<{ offset: number; questions: Question[]; unresolved: number[] }> => {
      const objectiveQuestions = batch.questions.filter(question => question.type !== 'essay');
      if (objectiveQuestions.length === 0) return { offset: batch.offset, questions: batch.questions, unresolved: [] };
      const questionsForModel = batch.questions.map((question, index) => ({
        questionIndex: index + 1,
        text: question.text.slice(0, 750),
        type: question.type,
        options: question.options.map(option => option.slice(0, 180)),
      }));
      const prompt = `أنت الآن في مرحلة «حل الاختبار بعد الاستخراج». استخدم الملف المرفق ومحتوى المصدر للوصول إلى الاختيار الصحيح فقط. لا تختار الخيار الأول افتراضيًا ولا تخمّن.

أعد JSON مختصرًا فقط بهذا الشكل: {"answers":[{"questionIndex":1,"correctIndex":0,"explanation":"سبب علمي مختصر يثبت لماذا هذا الاختيار صحيح."}]}

قواعد إلزامية:
- الرد يجب أن يحتوي على answers فقط، بلا Markdown أو نص خارج JSON. أضف explanation قصيرًا لكل سؤال موضوعي، بحد أقصى 240 حرفًا، يشرح سبب صحة الاختيار المحدد.
- correctIndex يبدأ من 0 ويشير إلى الاختيار الصحيح في القائمة كما هي.
- questionIndex يبدأ من 1 داخل هذه الدفعة، ولا تستخدم ترقيم الملف الكامل.
- يجب إرجاع عنصر واحد لكل سؤال موضوعي في الدفعة، وبنفس ترتيبها.
- راجع كل إجابة وشرح مقابل محتوى الملف والسؤال والاختيارات قبل إرجاعها.
- إذا لم تستطع إثبات الإجابة أو شرحها، أعد المحاولة داخليًا قبل الرد، ولا تضع اختيارًا عشوائيًا أو شرحًا إنشائيًا غير مستند.
- اكتب الشرح بالعربية عندما تكون واجهة المستخدم عربية، وبنفس لغة السؤال عندما تكون الواجهة إنجليزية.
- لا تغيّر نص السؤال أو ترتيب الاختيارات.

الأسئلة:
${JSON.stringify(questionsForModel, null, 2)}${sourceContext ? `\n\nمقتطف المصدر النصي للتحقق فقط:\n${sourceContext}` : ''}`;
      const requestOptions = {
        // Use the stable general AI route; the client still performs strict
        // answer-review validation before applying any answer.
        currentPage: 'quiz-creator-solving',
        expectedAnswerCount: objectiveQuestions.length,
        siteStatus: 'QuizSpace يعمل بشكل طبيعي',
        systemInstruction: isAr
            ? 'أنت مراجع إجابات أكاديمي شديد الدقة. أعد JSON صغيرًا يحتوي على questionIndex وcorrectIndex وشرح قصير لكل سؤال موضوعي. لا تكتب نصًا خارج JSON، ولا تختر الخيار الأول افتراضيًا، ولا تضع شرحًا غير مستند.'
          : 'You are a strict academic answer verifier. Return only compact JSON with questionIndex, correctIndex, and a brief evidence-based explanation for every objective question. Never default to the first option, invent an explanation, or add text outside JSON.',
      };
      if (sourceText) {
        const sourceKeyResult = applySourceAnswerKey(batch.questions, sourceText);
        // The pass that re-answered 39 rows of 47 in silence. It is the loudest thing a scan can do, so
        // it says what it did - and why it refused - on every run.
        if (sourceKeyResult.matched || sourceKeyResult.refusedReason) {
          console.info('SCAN-ANSWER-KEY', JSON.stringify({
            matched: sourceKeyResult.matched,
            overridden: sourceKeyResult.overridden,
            unnumbered: sourceKeyResult.unnumbered,
            refused: sourceKeyResult.refusedReason || null,
          }));
        }
        if (sourceKeyResult.matched === batch.questions.filter(question => question.type !== 'essay').length) {
          const sourceKeyQuestions = sourceKeyResult.questions.map(question => (
            question.type === 'essay' || question.explanation?.trim()
              ? question
              : {
                  ...question,
                  explanation: isAr
                    ? 'تم تثبيت هذا الاختيار وفق مفتاح الإجابة المرفق في الملف.'
                    : 'This choice was verified against the answer key included in the file.',
                }
          ));
          return { offset: batch.offset, questions: sourceKeyQuestions, unresolved: [] };
        }
      }

      const isPdfAttachment = attachment.kind === 'file' && attachment.mimeType === 'application/pdf';
      const primaryRequestOptions = isPdfAttachment || sourceContext
        ? requestOptions
        : { ...requestOptions, attachment };
      let lastError: unknown;
      for (let attempt = 1; attempt <= maxSolveAttempts; attempt += 1) {
        try {
          let response: { text: string };
          try {
            response = await askAI(`${prompt}\n\nمحاولة التحقق رقم ${attempt} من ${maxSolveAttempts}.`, primaryRequestOptions);
          } catch (error) {
            // Keep the fast text-only PDF request first and use the attachment
            // only as a visual fallback. The outer retry handles transient 429,
            // timeout, network, and malformed-JSON failures.
            if (!isPdfAttachment || sourceContext) throw error;
            console.warn('PDF answer-review request failed; retrying the same batch with the PDF attachment.', error);
            response = await askAI(
              `${prompt}\n\nملاحظة تشغيلية: استخدم مرفق PDF الآن فقط للتحقق البصري عند الحاجة، ولا تخمّن أو تغيّر ترتيب الخيارات.`,
              { ...requestOptions, attachment },
            );
          }
          const normalizedResponse = batch.questions.length === 1
            ? normalizeSingleQuestionReviewResponse(response.text, batch.offset, batch.questions[0]?.number)
            : response.text;
          const reviewedQuestions = applyVerifiedAnswerReviews(batch.questions, normalizedResponse, { allowPartial: true });
          const unresolved = reviewedQuestions.flatMap((question, index) =>
            question.type !== 'essay' && (question.correctIndex < 0 || question.correctIndex >= question.options.length) ? [index] : []
          );
          return { offset: batch.offset, questions: reviewedQuestions, unresolved };
        } catch (error) {
          lastError = error;
          if (attempt < maxSolveAttempts) {
            setOcrProgress(prev => prev ? {
              ...prev,
              message: `تعذر اعتماد دفعة الأسئلة ${batch.offset + 1}–${batch.offset + batch.questions.length} مؤقتًا. إعادة المحاولة ${attempt + 1} من ${maxSolveAttempts}...`,
            } : prev);
            await waitBeforeRetry(attempt);
          }
        }
      }

      throw lastError instanceof Error ? lastError : new Error('تعذر حل سؤال واحد بعد إعادة المحاولة.');
    };

    type SolvedBatch = { offset: number; questions: Question[]; unresolved: number[] };
    type FailedQuestion = { offset: number; question: Question };
    type RecoveryResult = { recovered: SolvedBatch[]; error: Error | null };
    const recoverFailedBatches = async (failedBatches: { offset: number; questions: Question[] }[]): Promise<RecoveryResult> => {
      const pendingQuestions: FailedQuestion[] = failedBatches.flatMap(batch =>
        batch.questions.map((question, index) => ({ offset: batch.offset + index, question }))
      );
      const recovered: SolvedBatch[] = [];
      let recoveryError: Error | null = null;
      for (let start = 0; start < pendingQuestions.length; start += maxConcurrentBatches) {
        const group = pendingQuestions.slice(start, start + maxConcurrentBatches);
        setOcrProgress(prev => prev ? {
          ...prev,
          message: `إعادة التحقق المتوازي من ${start + 1}–${Math.min(start + group.length, pendingQuestions.length)} سؤال غير معتمد؛ بدون اختيار تخميني...`,
        } : prev);
        const settled = await Promise.allSettled(group.map(item => solveBatch({ offset: item.offset, questions: [item.question] })));
        settled.forEach(result => {
          if (result.status === 'rejected') {
            recoveryError ??= result.reason instanceof Error ? result.reason : new Error('تعذر التحقق من سؤال أثناء recovery المتوازي.');
          } else if (result.value.unresolved.length > 0) {
            recoveryError ??= new Error('تعذر التحقق من سؤال أثناء recovery المتوازي.');
          } else {
            recovered.push(result.value);
          }
        });
        if (recoveryError) break;
      }
      return { recovered, error: recoveryError };
    };

    for (let groupStart = 0; groupStart < batches.length; groupStart += maxConcurrentBatches) {
      const group = batches.slice(groupStart, groupStart + maxConcurrentBatches);
      const groupFirst = group[0]?.offset || 0;
      const groupLast = Math.min(total, (group[group.length - 1]?.offset || 0) + (group[group.length - 1]?.questions.length || 0));
      setOcrProgress({
        stage: 'solving',
        current: groupFirst,
        total: Math.max(total, 1),
        percentage: Math.round((groupFirst / Math.max(total, 1)) * 100),
        message: `مرحلة حل الاختبار بعد الاستخراج: مراجعة الأسئلة ${groupFirst + 1}–${groupLast} من ${total} بدقة...`,
      });

      const settledGroup = await Promise.allSettled(group.map(batch => solveBatch(batch)));
      const solvedGroup = settledGroup
        .filter((result): result is PromiseFulfilledResult<SolvedBatch> => result.status === 'fulfilled')
        .map(result => result.value)
        .sort((left, right) => left.offset - right.offset);
      for (const solvedBatch of solvedGroup) {
        solvedQuestions.splice(solvedBatch.offset, solvedBatch.questions.length, ...solvedBatch.questions);
      }
      lastSolvedQuestionsRef.current = solvedQuestions.map(question => ({ ...question, options: [...question.options] }));
      let verifiedSoFar = solvedQuestions.filter(question => question.type === 'essay' || (question.correctIndex >= 0 && question.correctIndex < question.options.length)).length;
      setQuestions([...solvedQuestions]);
      setVerifiedQuestionsCount(verifiedSoFar);
      const failedBatches = settledGroup.flatMap((result, index) => {
        if (result.status === 'rejected') {
          const failedBatch = group[index];
          return failedBatch ? [failedBatch] : [];
        }
        return result.value.unresolved.flatMap(questionIndex => {
          const question = result.value.questions[questionIndex];
          return question ? [{ offset: result.value.offset + questionIndex, questions: [question] }] : [];
        });
      });
      let recoveryError: Error | null = null;
      if (failedBatches.length) {
        const recoveryResult = await recoverFailedBatches(failedBatches);
        for (const recoveredSingle of recoveryResult.recovered) {
          solvedQuestions.splice(recoveredSingle.offset, recoveredSingle.questions.length, ...recoveredSingle.questions);
        }
        lastSolvedQuestionsRef.current = solvedQuestions.map(question => ({ ...question, options: [...question.options] }));
        recoveryError = recoveryResult.error;
      }
      verifiedSoFar = solvedQuestions.filter(question => question.type === 'essay' || (question.correctIndex >= 0 && question.correctIndex < question.options.length)).length;
      setQuestions([...solvedQuestions]);
      setVerifiedQuestionsCount(verifiedSoFar);
      setOcrProgress({
        stage: 'solving',
        current: verifiedSoFar,
        total: Math.max(total, 1),
        percentage: Math.round((verifiedSoFar / Math.max(total, 1)) * 100),
        message: recoveryError
          ? `تعذر التحقق من بعض الأسئلة بعد recovery المتوازي؛ لن يتم حفظ إجابة غير معتمدة.`
          : failedBatches.length > 0
            ? `تم اعتماد ${verifiedSoFar} من ${total} سؤالًا بعد recovery متوازي، وجاري متابعة باقي الإجابات...`
            : `تم التحقق من ${verifiedSoFar} من ${total} سؤالًا. جاري متابعة باقي الإجابات بدقة...`,
      });
      if (recoveryError) throw recoveryError;
    }

    const unresolvedAfterRetries = getInvalidQuizQuestions(solvedQuestions).length;
    if (unresolvedAfterRetries > 0) {
      throw new Error(`تعذر حل ${unresolvedAfterRetries} سؤالاً بعد إعادة المحاولة. سيتم الاحتفاظ بالأسئلة وبالإجابات المعتمدة فقط.`);
    }
    setOcrProgress({
      stage: 'solving',
      current: total,
      total: Math.max(total, 1),
      percentage: 100,
      message: 'اكتملت مرحلة حل الاختبار بعد الاستخراج والتحقق من الإجابات. الاختبار جاهز للمراجعة والحفظ.',
    });
    return solvedQuestions;
  };

  const prepareAndSolveExtractedQuiz = async (result: { title: string; description: string; quiz: Quiz }) => {
    const sourceName = extractedAttachmentRef.current?.name || uploadedFile?.name || '';
    const sourceQuestions = result.quiz.questions || [];
    const sourceTextForLanguage = sourceQuestions.map((question) => [question.text, ...(question.options || []), question.explanation || ''].join(' ')).join(' ');
    const sourceLooksEnglish = /[A-Za-z]{8,}/.test(sourceTextForLanguage) && !/[\u0600-\u06FF]/u.test(sourceTextForLanguage);
    // A manual name wins over whatever the run produced; only the AI-name
    // lock (or an empty field) hands the naming to the run.
    const manualTitle = !aiNameLockedRef.current ? title.trim() : '';
    const effectiveTitle = manualTitle || (isGenericExtractionTitle(result.title) || (sourceLooksEnglish && /[\u0600-\u06FF]/u.test(result.title))
      ? deriveLocalQuizTitle(sourceName)
      : result.title.trim());
    const isGenerateRun = fileRunModeRef.current === 'generate';
    const effectiveDescription = result.description?.trim() && !(sourceLooksEnglish && /[\u0600-\u06FF]/u.test(result.description))
      ? result.description.trim()
      : isGenerateRun
        ? (sourceLooksEnglish
          ? `New questions generated from ${deriveLocalQuizTitle(sourceName)}.`
          : `أسئلة جديدة مولدة من محتوى ${deriveLocalQuizTitle(sourceName)}.`)
        : sourceLooksEnglish
          ? `Questions extracted from ${deriveLocalQuizTitle(sourceName)}.`
          : `أسئلة مستخرجة من محتوى ${deriveLocalQuizTitle(sourceName)}.`;
    setTitle(effectiveTitle);
    setDescription(effectiveDescription);
    // If a narrowing removed rows the model actually returned, say so: a shorter quiz with no
    // explanation is the complaint this whole rebuild started from.
    const typeFiltered = fileRunModeRef.current === 'generate'
      ? sourceQuestions
      : filterGeneratedQuestionsByType(sourceQuestions, preferredQuestionTypes);
    const removedByTypeNarrowing = Math.max(0, sourceQuestions.length - typeFiltered.length);
    if (removedByTypeNarrowing > 0) {
      setDedupStatus(`اتشال ${removedByTypeNarrowing} سؤال لأن نوعه مش من الأنواع اللي اخترتها. فعّل النوع من الفلاتر لو عايزه.`);
    }
    // Two passes each number their own rows from one, so the merged set is renumbered once, by the
    // paper's own labels where a row carries one. p8's draft ran 1,2,3,4,5,1,3,4,5,6,1 without this.
    const draftQuestions = renumberExtractedQuestions(typeFiltered
      // A row the worker flagged because it could not place its choices is kept, with its stem and
      // no choices, so the editor asks for them instead of the paper quietly coming back one
      // question short. Saving or publishing it is refused by getInvalidQuizQuestions, so a flagged
      // row can never reach a student. An unflagged row with no choices is still dropped: that is a
      // row with nothing to fix.
      .filter((question: any) => question?.type === 'essay'
        || (Array.isArray(question?.options) && question.options.filter((option: unknown) => typeof option === 'string' && option.trim()).length >= 2)
        || (question?.optionsUnreadable === true && String(question?.text || '').trim().length > 0))
      // A bare sentence with no choices and no answer is a description of the document, not a
      // question from it; a live extraction put the topic line in as row 1.
      .filter((question: any) => isQuestionRow(question))
      .map((question: any, index: number) => ({
        ...question,
        id: question.id || `q-post-extraction-${index}-${Date.now()}`,
      }))) as Question[];
    // Whatever removed a row on the client, the count has to say so: he must never see 77 when the
    // file produced 79 without being told two rows were removed.
    const removedOnClient = Math.max(0, sourceQuestions.length - draftQuestions.length);
    if (removedOnClient > 0) {
      setRowsDroppedNotice(`الملف رجّع ${sourceQuestions.length} سؤال، والمحرر أخد ${draftQuestions.length}. ${removedOnClient} سؤال مالهمش شكل سؤال كامل فمادخلوش.`);
    } else {
      setRowsDroppedNotice(null);
    }
    if (draftQuestions.length === 0) {
      throw new Error(fileProcessErrorMessage(fileRunModeRef.current, null, isAr));
    }
    const attachment = extractedAttachmentRef.current;
    const draftFileType = attachment
      ? attachment.kind === 'image' ? 'image' : attachment.mimeType === 'application/pdf' ? 'pdf' : 'document'
      : fileType || 'document';
    extractedDraftActiveRef.current = true;
    extractedDraftMetaRef.current = {
      fileName: attachment?.name || uploadedFile?.name || 'ملف مستخرج سابق',
      fileType: draftFileType,
    };
    const sourceImagePreview = attachment?.kind === 'image'
      ? (uploadedFilePreview || `data:${attachment.mimeType || 'image/png'};base64,${attachment.data}`)
      : null;
    if (sourceImagePreview) {
      setExtractedSourcePreview({
        url: sourceImagePreview,
        name: attachment?.name || uploadedFile?.name || 'صورة المصدر',
      });
    }
    saveExtractedQuizDraft({
      ownerId: draftOwnerId,
      title: effectiveTitle,
      description: effectiveDescription,
      category,
      timeLimit,
      questions: draftQuestions,
      fileName: attachment?.name || 'ملف مستخرج سابق',
      fileType: draftFileType,
    });
    lastSolvedQuestionsRef.current = draftQuestions.map(question => ({ ...question, options: [...question.options] }));
    setQuestions(draftQuestions);
    // The result/review section of the file page: what landed, through which
    // door, from which file. The editor below it is the review itself.
    const noteFileResult = (count: number) => setFileResult({
      mode: fileRunModeRef.current,
      count,
      fileName: sourceName || extractedDraftMetaRef.current?.fileName || '',
    });
    setAiSavedQuizId(null);
    setPostExtractionSolvePending(true);
    setOcrProgress({
      stage: 'solving',
      current: 0,
      total: draftQuestions.length,
      percentage: 0,
      message: `تم استخراج «${sourceName || effectiveTitle}». جارٍ فحص الإجابات الموجودة في المصدر قبل الحفظ...`,
    });
    try {
      // Literal extraction must not trigger a second, unrelated AI solve call.
      // If the document has no explicit answer key, preserve the extracted
      // questions and let the creator solve them manually instead of leaving
      // the card stuck at 100% while another provider tries to guess answers.
      if (fileRunModeRef.current === 'generate') {
        setManualSolveOnlyNotice(null);
        setPostExtractionSolvePending(false);
        setIsProcessingOcr(false);
        setOcrProgress(null);
        noteFileResult(draftQuestions.length);
        goToEditor();
        return;
      }
      const unresolvedObjectiveCount = draftQuestions.filter(question =>
        question.type !== 'essay' && (question.correctIndex < 0 || question.correctIndex >= question.options.length)
      ).length;
      if (unresolvedObjectiveCount > 0) {
        const notice = isAr
          ? `تم استخراج ${draftQuestions.length} سؤالًا من الملف، لكن ${unresolvedObjectiveCount} سؤالًا لا يملك إجابة موثقة داخل المصدر. تم إيقاف التدقيق الآلي وحفظ الأسئلة أمامك للحل اليدوي دون تخمين.`
          : `${draftQuestions.length} questions were extracted, but ${unresolvedObjectiveCount} objective questions have no verified answer in the source. Automatic guessing was skipped; the questions are ready for manual solving.`;
        setManualSolveOnlyNotice(notice);
        setPostExtractionSolvePending(false);
        setIsProcessingOcr(false);
        setOcrProgress(null);
        noteFileResult(draftQuestions.length);
        goToEditor();
        return;
      }

      let sourceText = '';
      if (uploadedFile && fileType === 'pdf') {
        try {
          setOcrProgress(prev => prev ? { ...prev, message: 'جاري تجهيز النص المصدر للتحقق السريع من إجابات الاختبار...' } : prev);
          const extractedText = (await extractTextFromPdf(uploadedFile)).filter(Boolean).join('\n').trim();
          // Very short PDF text usually means a scanned/image-only document;
          // keep the original PDF attachment for vision verification in that case.
          if (extractedText.length >= 500) sourceText = extractedText;
        } catch (error) {
          console.warn('Local PDF text extraction for answer verification failed; using the original attachment.', error);
        }
      }
      const solvedQuestions = await solveExtractedQuiz(draftQuestions, sourceText);
      // Persist the latest verified state before the database write so a refresh
      // or a transient save error cannot restore the pre-solve draft.
      saveExtractedQuizDraft({
        ownerId: draftOwnerId,
        title: effectiveTitle,
        description: effectiveDescription,
        category,
        timeLimit,
        questions: solvedQuestions,
        fileName: attachment?.name || 'ملف مستخرج سابق',
        fileType: draftFileType,
      });
      setOcrProgress({
        stage: 'saving',
        current: solvedQuestions.length,
        total: solvedQuestions.length,
        percentage: 100,
        message: `اكتمل حل «${effectiveTitle}» بعد الاستخراج. جاري حفظ الاختبار بعد التحقق من كل الإجابات...`,
      });
      previewOpenedRef.current = false;
      const saved = await handlePublishQuiz(solvedQuestions, { title: effectiveTitle, description: effectiveDescription }, { keepCreatorOpen: true });
      // Opening the review preview is the normal outcome here: answers were verified and the user confirms the save.
      // Only a real failure to reach the preview or the save may show the "verification failed" notice.
      const openedPreview = previewOpenedRef.current;
      previewOpenedRef.current = false;
      if (!saved && !openedPreview) throw new Error('تعذر حفظ الاختبار بعد اكتمال التحقق من الإجابات.');
      if (saved) clearExtractedQuizDraft(draftOwnerId);
      setQuestions(solvedQuestions);
      setVerifiedQuestionsCount(solvedQuestions.length);
      setManualSolveOnlyNotice(null);
      setPostExtractionSolvePending(false);
      noteFileResult(solvedQuestions.length);
      goToEditor();
      // Keep the source preview in its own state so it remains visible after
      // the upload controls are reset for a possible next extraction.
      setUploadedFile(null);
      setUploadedFilePreview(null);
      setFileType(null);
      setFileCustomPrompt('');
      setIsProcessingOcr(false);
      setOcrProgress(null);
    } catch (error) {
      // Never leave the user trapped in the solving stage. The extracted draft
      // is still useful, but unresolved answers must be handled manually rather
      // than guessed or silently saved as correct.
      console.warn('Post-extraction answer verification failed; switching to manual solving.', error);
      const notice = isAr
        ? 'تعذر التحقق الآلي من إجابات هذا الـquiz بشكل موثوق. تم تجاوز مرحلة الحل تلقائيًا، والأسئلة محفوظة أمامك للحل اليدوي. هذا الـquiz غير مسموح حله آليًا لتجنب أي مشاكل؛ يرجى حل الاختبار يدويًا.'
        : 'Automatic answer verification for this quiz was not reliable. The solve stage was skipped and the extracted questions are ready for manual solving. This quiz is not eligible for automatic solving; please solve it manually to avoid errors.';
      const preservedQuestions = lastSolvedQuestionsRef.current.length > 0 ? lastSolvedQuestionsRef.current : draftQuestions;
      setQuestions(preservedQuestions);
      const verifiedSoFar = countVerifiedQuizQuestions(preservedQuestions);
      setVerifiedQuestionsCount(verifiedSoFar > 0 ? verifiedSoFar : null);
      saveExtractedQuizDraft({
        ownerId: draftOwnerId,
        title: effectiveTitle,
        description: effectiveDescription,
        category,
        timeLimit,
        questions: preservedQuestions,
        fileName: attachment?.name || 'ملف مستخرج سابق',
        fileType: draftFileType,
      });
      setManualSolveOnlyNotice(notice);
      setOcrError(null);
      setPostExtractionSolvePending(false);
      setIsProcessingOcr(false);
      setOcrProgress(null);
      noteFileResult(preservedQuestions.length);
      goToEditor();
      return;
    }
  };

  const retryPostExtractionSolve = async () => {
    const draftQuestions = questions.filter(question => question.text.trim());
    if (!extractedAttachmentRef.current || draftQuestions.length === 0) {
      await handleProcessDocument();
      return;
    }
    setIsProcessingOcr(true);
    setActiveMode('ocr');
    setOcrError(null);
    setManualSolveOnlyNotice(null);
    try {
      await prepareAndSolveExtractedQuiz({
        title,
        description,
        quiz: {
          id: '',
          title,
          description,
          creatorId: userId,
          creatorName,
          questions: draftQuestions,
          totalPlays: 0,
          avgRating: 0,
          ratingsCount: 0,
          timeLimit,
          createdAt: new Date().toISOString(),
          category,
        },
      });
    } catch (error: any) {
      setOcrError(fileProcessErrorMessage(fileRunModeRef.current, error?.message, isAr));
      setIsProcessingOcr(false);
      setOcrProgress(null);
    }
  };

  const handleResumeExtractedDraft = (draftOverride?: typeof pendingExtractedDraft) => {
    const draft = draftOverride ?? pendingExtractedDraft;
    if (!draft) return;
    setTitle(draft.title);
    setDescription(draft.description);
    setCategory(draft.category);
    setTimeLimit(draft.timeLimit);
    extractedDraftActiveRef.current = true;
    extractedDraftMetaRef.current = { fileName: draft.fileName, fileType: draft.fileType };
    lastSolvedQuestionsRef.current = draft.questions.map(question => ({ ...question, options: [...question.options] }));
    setQuestions(draft.questions);
    const unresolvedCount = draft.questions.filter(question =>
      question.type !== 'essay' && (question.correctIndex < 0 || question.correctIndex >= question.options.length)
    ).length;
    setVerifiedQuestionsCount(unresolvedCount === 0 ? draft.questions.length : null);
    setPostExtractionSolvePending(unresolvedCount > 0);
    setOcrError(null);
    setManualSolveOnlyNotice(unresolvedCount > 0
      ? (isAr ? `هذا الـquiz غير مسموح حله آليًا لعدم وجود إجابات موثوقة. يرجى حل الاختبار يدويًا لتجنب أي مشاكل. الأسئلة المستخرجة محفوظة أمامك.` : `This quiz is not eligible for automatic solving because verified answers are unavailable. Please solve it manually to avoid errors. The extracted questions are preserved below.`)
      : null);
    goToEditor();
    navigateCreate('manual', { resume: '' });
    setShowResumeExtractedDraft(false);
    setPendingExtractedDraft(null);
    setResumePromptAnswered(true);
    setSaveError(null);
  };

  const handleDiscardExtractedDraft = () => {
    // Two stores can bring the old quiz back: the local draft and a remembered extraction job that
    // the resume effect re-runs. Clearing only the draft left the job to refill the editor, which is
    // why «مسح كل الأسئلة» looked like it did nothing after a reload.
    const rememberedJobId = getRememberedExtractionJobId();
    if (rememberedJobId) clearRememberedExtractionJobId(rememberedJobId);
    hasCheckedPendingExtractionJob.current = true;
    clearExtractedQuizDraft(draftOwnerId);
    try {
      localStorage.removeItem(getQuizCreatorDraftKey(draftOwnerId));
    } catch {
      // Ignore storage restrictions; the visible editor is still reset below.
    }
    setPendingExtractedDraft(null);
    setShowResumeExtractedDraft(false);
    setResumePromptAnswered(true);
    setTitle('');
    setDescription('');
    setCategory('عام');
    setTimeLimit(0);
    lastSolvedQuestionsRef.current = [];
    extractedDraftActiveRef.current = false;
    extractedDraftMetaRef.current = null;
    // A new quiz starts at the source step, not in an editor holding one empty row.
    setActiveMode('manual');
    setWizardStep(1);
    setSourceKind(null);
    setQuestions([{
      id: 'q-initial-0',
      type: 'mcq',
      text: '',
      options: ['', '', '', ''],
      correctIndex: 0,
      explanation: '',
    }]);
    navigateCreate(null, { resume: '' });
    setPostExtractionSolvePending(false);
    setOcrError(null);
    setSaveError(null);
    setUploadedFile(null);
    setUploadedFilePreview(null);
    setFileType(null);
    extractedAttachmentRef.current = null;
  };

  // Helper to split image into vertical chunks for better processing
  const splitImageIntoParts = async (file: File, parts: number = 3): Promise<string[]> => {
    // Canvas cannot preserve animated GIF frames and can silently change the
    // encoding for AVIF. Keep these formats byte-for-byte intact and let the
    // model receive the original asset instead of a black/flattened rendition.
    if (file.type === 'image/gif' || file.type === 'image/avif') {
      return [await convertToBase64(file)];
    }

    return new Promise((resolve, reject) => {
      const objectUrl = URL.createObjectURL(file);
      const img = new Image();
      const cleanup = () => URL.revokeObjectURL(objectUrl);
      img.onload = () => {
        try {
          const canvas = document.createElement('canvas');
          const ctx = canvas.getContext('2d');
          if (!ctx) throw new Error('Failed to create canvas context');

          const safeParts = Math.max(1, Math.min(8, Math.floor(parts) || 1));
          const partHeight = Math.max(1, Math.floor(img.height / safeParts));
          const result: string[] = [];
          for (let i = 0; i < safeParts; i++) {
            const sourceY = i * partHeight;
            const currentHeight = i === safeParts - 1 ? img.height - sourceY : partHeight;
            canvas.width = img.width;
            canvas.height = currentHeight;
            ctx.clearRect(0, 0, canvas.width, canvas.height);
            ctx.drawImage(img, 0, sourceY, img.width, currentHeight, 0, 0, img.width, currentHeight);
            result.push(canvas.toDataURL(file.type || 'image/png'));
          }
          cleanup();
          resolve(result);
        } catch (error) {
          cleanup();
          reject(error);
        }
      };
      img.onerror = (error) => {
        cleanup();
        reject(error);
      };
      img.src = objectUrl;
    });
  };

  // Drag and drop handlers
  const handleDrag = (e: React.DragEvent) => {
    e.preventDefault();
    e.stopPropagation();
    if (e.type === "dragenter" || e.type === "dragover") {
      setDragActive(true);
    } else if (e.type === "dragleave") {
      setDragActive(false);
    }
  };

  const handleDrop = async (e: React.DragEvent) => {
    e.preventDefault();
    e.stopPropagation();
    setDragActive(false);

    if (e.dataTransfer.files && e.dataTransfer.files[0]) {
      const file = e.dataTransfer.files[0];
      processSelectedFile(file);
    }
  };

  const processSelectedFile = (file: File) => {
    // Each page takes only its own source: image pages take images, file
    // pages take documents. A wrong drop is refused plainly, with the page
    // that does take it named, instead of silently changing the method.
    const isImage = file.type.startsWith('image/');
    if (sourceKind === 'image' && !isImage) {
      setOcrError(isAr
        ? `«${file.name}» مش صورة. الصفحة دي للصور بس؛ الملفات ليها صفحتها: «${extractionMode === 'generate' ? 'توليد من ملف' : 'استخراج من ملف'}» من قائمة طرق الإنشاء.`
        : `“${file.name}” is not an image. This page takes images only; documents have their own page from the creation methods list.`);
      return;
    }
    if (sourceKind === 'file' && isImage) {
      setOcrError(isAr
        ? `«${file.name}» صورة. الصفحة دي للملفات بس؛ الصور ليها صفحتها: «${extractionMode === 'generate' ? 'توليد من صورة' : 'استخراج من صورة'}» من قائمة طرق الإنشاء.`
        : `“${file.name}” is an image. This page takes documents only; images have their own page from the creation methods list.`);
      return;
    }
    lastSolvedQuestionsRef.current = [];
    extractedDraftActiveRef.current = true;
    extractedDraftMetaRef.current = {
      fileName: file.name,
      fileType: file.type.startsWith('image/') ? 'image' : file.type === 'application/pdf' ? 'pdf' : 'document',
    };
    extractedAttachmentRef.current = null;
    setPostExtractionSolvePending(false);
    setVerifiedQuestionsCount(null);
    setExtractedSourcePreview(null);
    setOcrError(null);
    setFileResult(null);
    setManualSolveOnlyNotice(null);
    setGenerationCoverage(null);
    window.dispatchEvent(new CustomEvent('quizspace:generation-coverage-clear'));
    setFileGuidance('');
    setFileGuidanceMessages([]);
    setFileGuidanceError(null);
    setUploadedFile(file);
    if (file.type.startsWith('image/')) {
      setFileType('image');
      const reader = new FileReader();
      reader.onloadend = () => {
        setUploadedFilePreview(reader.result as string);
      };
      reader.readAsDataURL(file);
    } else {
      const isOfficeDocument = /wordprocessingml|msword|spreadsheetml|excel|presentationml|powerpoint/i.test(file.type) || /\.(docx?|xlsx?|pptx?)$/i.test(file.name);
      setFileType(isOfficeDocument ? 'document' : 'pdf');
      setUploadedFilePreview(null);
    }
  };

  const handleFileChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    if (e.target.files && e.target.files[0]) {
      const file = e.target.files[0];
      processSelectedFile(file);
    }
  };

  // «اعملّي اختبار» from «مذاكرتي»: the stored study file itself was handed
  // over in module memory (studyHubV2 stash) and this page was opened via
  // the generate-from-file door. Take the file into the normal picker state
  // — count/types/instruction stay the member's choices here. An image
  // study file belongs on the generate-from-image page, so re-point there
  // first and take the handoff once that page is the route.
  const studyHandoffTakenRef = React.useRef(false);
  React.useEffect(() => {
    if (quizToEdit || studyHandoffTakenRef.current) return;
    if (routeMethodSlug !== 'generate-file' && routeMethodSlug !== 'generate-image') return;
    const handoff = peekStudyQuizFile();
    if (!handoff) return;
    const isImage = handoff.file.type.startsWith('image/');
    if (isImage && routeMethodSlug !== 'generate-image') {
      navigateCreate('generate-image', {}, true);
      return;
    }
    if (!isImage && routeMethodSlug !== 'generate-file') {
      navigateCreate('generate-file', {}, true);
      return;
    }
    // The route effect sets sourceKind in the same commit the slug changes;
    // wait for it to match or processSelectedFile would refuse the file as
    // belonging to the other page.
    if (isImage && sourceKind !== 'image') return;
    if (!isImage && sourceKind !== 'file') return;
    studyHandoffTakenRef.current = true;
    const taken = takeStudyQuizFile();
    if (!taken) return;
    processSelectedFile(taken.file);
    setTitle((current) => current.trim() ? current : `${taken.subjectName} — ${taken.materialTitle}`);
    setFileCustomPrompt((current) => current.trim()
      ? current
      : `الاختبار ده من مادة «${taken.subjectName}» — «${taken.materialTitle}». ركّز على محتوى الملف المرفق نفسه.`);
    // processSelectedFile is re-created per render; the ref guard makes this
    // one-shot per mount, keyed on the route arriving at a file page.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [routeMethodSlug, sourceKind, quizToEdit, navigateCreate]);

  // Call Direct Document Upload & AI Processing (Fast & Powerful Files API with Sequential Batch extraction)
  const handleProcessDocument = async (modeOverride?: 'literal' | 'generate') => {
    // One user action, one ledger. Cleared here and nowhere else, because the pipeline below can run a
    // second time for the same click: its fallback used to start with an empty ledger and read the
    // whole paper again, which is where a second copy of every question came from.
    resetScanLedger(scanRunKey(uploadedFile));
    if (!uploadedFile) return;
    // Pages the run did not send, and why: the fallback loop fills this and the DIAG warning below
    // reads it. It used to be declared inside the scan branch only, so the warning that reads it threw
    // a ReferenceError whenever it ran - the segment never printed and the warning never published.
    const skippedPageNotes: string[] = [];
    const cappedFallbackPages: string[] = [];
    const activeExtractionMode = modeOverride || extractionMode;
    fileRunModeRef.current = activeExtractionMode;
    if (isGenerating) return;
      const appendFigureQuestions = async (target: any, baseInstruction: string): Promise<GenerationCoverage[]> => {
        // Literal mode extracts the paper's own questions; the figure pass invents two or three new
        // ones per figure and merges them over the extracted rows. On a text-layer bank that merge
        // dropped paper questions, replaced complete stems with a figure read's truncated ones, and
        // its image coverage made the banner call a clean text file a scanned one. Inventing from
        // figures belongs to generate mode only.
        if (activeExtractionMode === 'literal') return [];
        // The figures are generated by their own calls, so they have their own coverage. Whoever
        // publishes the banner needs it, otherwise the count describes the text pass only.
        const figureCoverages: GenerationCoverage[] = [];
    // Figures and labelled drawings inside a text PDF: read those pages as images and add their questions.
      if (target && (/\.pdf$/i.test(uploadedFile.name) || uploadedFile.type === 'application/pdf')) {
        try {
          const figureFiles = await renderPdfFigurePagesToImageFiles(uploadedFile);
          for (let index = 0; index < figureFiles.length; index++) {
            setOcrProgress(prev => prev ? { ...prev, message: isAr ? `جاري قراءة الرسومات والصور داخل الملف (${index + 1} من ${figureFiles.length})...` : `Reading figures and images in the file (${index + 1} of ${figureFiles.length})...` } : prev);
            const figureFile = figureFiles[index];
            const dataUrl = await new Promise<string>((resolve, reject) => {
              const reader = new FileReader();
              reader.onerror = () => reject(new Error('تعذر قراءة الرسم من الملف.'));
              reader.onload = () => typeof reader.result === 'string' ? resolve(reader.result) : reject(new Error('تعذر قراءة الرسم من الملف.'));
              reader.readAsDataURL(figureFile);
            });
            const figureOcr = await ocrAttachment({ name: figureFile.name, data: dataUrl.slice(dataUrl.indexOf(',') + 1), mimeType: figureFile.type || 'image/jpeg' });
            if (figureOcr.failed.length || figureOcr.truncated || !figureOcr.text.trim()) {
              throw new Error('تعذر قراءة الرسم أو الصفحة كاملة للتحقق من أسئلتها.');
            }
            const figureQuiz = await generateQuizFromTranscription({
              transcription: figureOcr.text,
              pageCount: figureOcr.pages,
              customInstruction: `${baseInstruction || ''}\nاعتمد فقط على الرسومات والصور والمخططات والجداول المصوّرة وما عليها من أسماء وبيانات. لا تكرر أسئلة من النص العادي للصفحة. اكتب 2 إلى 3 أسئلة لكل رسم أو جدول أو مخطط.`,
            });
            if (figureQuiz?.coverage) figureCoverages.push(figureQuiz.coverage);
            if (Array.isArray(figureQuiz?.questions) && figureQuiz.questions.length > 0 && Array.isArray(target?.quiz?.questions)) {
              const merged = mergeScannedFigureQuestions(target.quiz.questions, figureQuiz.questions);
              target.quiz.questions = merged.questions;
              console.info('Scanned-PDF figure questions merged', { figureIndex: index + 1, figurePages: figureOcr.pages, figureQuestions: figureQuiz.questions.length, mergedQuestions: merged.questions.length, crossSourceDuplicatesRemoved: merged.duplicatesDropped });
            }
          }
        } catch (figureError) {
          // The figures are an extra. The text questions are already complete, so never fail the quiz for them.
          console.warn('Figure reading skipped:', figureError);
        }
      }
      return figureCoverages;
      };
    if (userPlan === 'Free' && fileUses <= 0) {
      setShowPaywallOcr(true);
      return;
    }
    // One run key for everything this press fans out into, so the server
    // counts one file use however many page calls the run makes.
    beginFileUseRun();
    // Decrement counter (Free only; paid plans answer to the server limit)
    if (userPlan === 'Free') {
      const nextVal = Math.max(0, fileUses - 1);
      setFileUses(nextVal);
      localStorage.setItem('cosmo_limit_file_ocr', nextVal.toString());
    }
    setIsProcessingOcr(true);
    setOcrError(null);
    setFileResult(null);

    // Step 1: Uploading and analyzing metadata, named for the chosen door.
    setOcrProgress({
      stage: 'analyzing',
      current: 0,
      total: 1,
      percentage: 0,
      message: activeExtractionMode === 'generate'
        ? (isAr ? 'الخطوة 1: جاري قراءة شرح الملف لتوليد أسئلة جديدة منه...' : 'Step 1: Reading the file to generate new questions from it...')
        : (isAr ? 'الخطوة 1: جاري تجهيز النص واستخراج الأسئلة الموجودة بدقة...' : 'Step 1: Preparing the document text and extracting its questions...'),
    });

    const fallbackInstruction = `${fileCustomPrompt || ''}\n\n${buildQuestionTypeInstruction(preferredQuestionTypes, false)}`;

    try {
      // Android Chrome can report an empty File.type for Office documents.
      // Infer it from the extension so extraction and answer review receive the
      // original DOCX/PDF/PPTX contract instead of being mislabeled as a PDF.
      const lowerFileName = uploadedFile.name.toLowerCase();
      const inferredMimeType = uploadedFile.type || (
        lowerFileName.endsWith('.pdf') ? 'application/pdf' :
        lowerFileName.endsWith('.docx') ? 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' :
        lowerFileName.endsWith('.doc') ? 'application/msword' :
        lowerFileName.endsWith('.xlsx') ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' :
        lowerFileName.endsWith('.xls') ? 'application/vnd.ms-excel' :
        lowerFileName.endsWith('.pptx') ? 'application/vnd.openxmlformats-officedocument.presentationml.presentation' :
        lowerFileName.endsWith('.ppt') ? 'application/vnd.ms-powerpoint' :
        lowerFileName.endsWith('.txt') ? 'text/plain' :
        lowerFileName.endsWith('.md') ? 'text/markdown' :
        'application/octet-stream'
      );
      extractedAttachmentRef.current = {
        // Keep the attachment lazy. The extraction job uploads the File
        // directly; converting it to Base64 here duplicated the full read
        // before the Worker had even started. The answer-review phase fills
        // this field only when a model actually needs the raw attachment.
        data: '',
        mimeType: inferredMimeType,
        name: uploadedFile.name,
        kind: inferredMimeType.startsWith('image/') ? 'image' : 'file',
      };

      // The File object is uploaded directly by the extraction job. Keep the
      // legacy fields empty so no duplicate Base64 read is performed here.
      const fileUri = '';
      const fileUploadName = uploadedFile.name;
      const totalPages = 1;

      // Keep the type contract language-neutral. The Worker separately detects
      // the source language; using the UI language here could make an English
      // document look like an Arabic generation request.
      const typePromptSuffix = `\n\n${buildQuestionTypeInstruction(preferredQuestionTypes, false)}`;
      const effectiveInstruction = `${fileCustomPrompt || ''}${typePromptSuffix}`;

      // Step 2: Extract ready-made questions first. If the document is explanatory
      // text without explicit questions, automatically retry in generation mode.
      if (isGenerating) return;
      let result;
      try {
        result = await generateAndSaveQuiz({
          type: 'file_direct',
          fileUri,
          fileUploadName,
          sourceFile: uploadedFile,
          mimeType: inferredMimeType,
          totalPages,
          extractionMode: activeExtractionMode,
          customInstruction: effectiveInstruction || undefined,
          // 0 means all possible questions; a positive value requests that exact count.
          totalQuestions: pdfCount,
          userId,
          creatorName,
          category: 'عام',
          persist: false,
          // Generation goes through the server job -> gateway agent pool; only literal
          // extraction uses the browser scanned-page pipeline.
          scanPdfPages: activeExtractionMode === 'literal' && (inferredMimeType === 'application/pdf' || uploadedFile.name.toLowerCase().endsWith('.pdf')),
        });
      } catch (extractionError: any) {
        if (activeExtractionMode !== 'literal') throw extractionError;
        if (inferredMimeType === 'application/pdf' || uploadedFile.name.toLowerCase().endsWith('.pdf')) {
          throw new Error(isAr
            ? 'تعذر استخراج أسئلة مكتوبة من هذا الملف بوضع الاستخراج الحرفي. إذا كان الملف مصورًا، اختر وضع إنشاء الأسئلة ليتم نسخ كل صفحة أولًا. لم يتم إنشاء اختبار جزئي.'
            : 'No written questions could be extracted in literal mode. If this is a scanned PDF, choose Generate mode so each page is transcribed first. No partial quiz was created.');
        }
        // Extraction and generation are separated: a failed extraction never
        // silently becomes generation. The member chooses generation himself.
        throw new Error(isAr
          ? 'تعذر استخراج أسئلة موجودة من هذا الملف بوضع الاستخراج. لم يتم توليد أسئلة بدلًا منها؛ اختر «توليد أسئلة جديدة» بنفسك لو عايز أسئلة من شرح الملف.'
          : 'No existing questions could be extracted from this file in extraction mode. Nothing was generated instead; choose Generate yourself if you want new questions from the material.');
      }

      const hasUsableQuestions = Array.isArray(result?.quiz?.questions) && result.quiz.questions.some((question: any) =>
        question?.type === 'essay' || (Array.isArray(question?.options) && question.options.filter((option: unknown) => typeof option === 'string' && option.trim()).length >= 2)
      );
      const extractedQuestionCount = Array.isArray(result?.quiz?.questions) ? result.quiz.questions.length : 0;
      // A long lecture can contain a few incidental MCQs even though most of
      // the material is explanatory. Do not present those few items as the
      // complete quiz; switch to content generation and keep automatic count
      // (0) so the model covers the whole document.
      // A photo or screenshot is one page: a handful of questions from it is a complete result, never a failure.
      const isImageUpload = inferredMimeType.startsWith('image/');
      const lowCoverageLiteralResult = activeExtractionMode === 'literal'
        && !isImageUpload
        && uploadedFile.size >= 30_000
        && extractedQuestionCount > 0
        && extractedQuestionCount < 10;
      const lowCoverageGeneratedResult = activeExtractionMode === 'generate'
        && pdfCount > 0
        && extractedQuestionCount < pdfCount;
      if (activeExtractionMode === 'literal' && !hasUsableQuestions) {
        throw new Error(isAr
          ? 'لم نجد أسئلة موجودة قابلة للاستخراج في هذا الملف. لم يتم توليد أسئلة بدلًا منها؛ اختر «توليد أسئلة جديدة» بنفسك لو عايز أسئلة من شرح الملف.'
          : 'No existing questions could be extracted from this file. Nothing was generated instead; choose Generate yourself if you want new questions from the material.');
      }
      if (lowCoverageLiteralResult) {
        // Few extracted questions is the extraction result, full stop: it is
        // reported, never topped up with generated questions.
        showToast(
          'info',
          isAr
            ? `استخرجنا ${extractedQuestionCount} سؤالًا موجودًا في الملف فقط، من غير توليد أي أسئلة إضافية. لو عايز أسئلة جديدة من شرح الملف اختر «توليد أسئلة جديدة».`
            : `Extracted only the ${extractedQuestionCount} question(s) present in the file, with nothing generated. Choose Generate if you want new questions from the material.`,
        );
      }

      if (lowCoverageGeneratedResult) {
        throw new Error('The document generation returned too few usable questions; retrying with the full extracted text.');
      }

      // Direct agent generation is final: exact count/types, answers already
      // marked. No figure-question append (would break the count) and no
      // post-generation solve pass (slow, and it re-judged correct answers).
      const primaryFigureCoverages = activeExtractionMode === 'generate'
        ? []
        : await appendFigureQuestions(result, effectiveInstruction);
      await prepareAndSolveExtractedQuiz(result);
      // Published here, after the figure pass, so the banner counts the questions the editor holds.
      publishGenerationCoverage(mergeGenerationCoverage(
        [result?.coverage, ...primaryFigureCoverages],
        Array.isArray(result?.questions) ? result.questions.length : 0,
      ));
      fillGenericTitleAfterRun(title, Array.isArray(result?.quiz?.questions) ? result.quiz.questions : []);
      return; // Handled completely
    } catch (err: any) {
      // Generation has ONE path: the direct agent job. A failure there is
      // reported honestly; it never falls into the legacy page-by-page
      // section composer that took minutes and dropped most questions.
      if (activeExtractionMode === 'generate') {
        surfaceDailyCap(err);
        if (/استخدامات الملفات المجانية|حد استخدام الملفات في باقتك/.test(String(err?.message || ''))) {
          setFileUses(0);
          localStorage.setItem('cosmo_limit_file_ocr', '0');
        } else {
          refundFreeUse('file');
        }
        setOcrError(fileProcessErrorMessage('generate', err?.message, isAr));
        setIsProcessingOcr(false);
        setOcrProgress(null);
        return;
      }
      surfaceDailyCap(err);
      console.warn('Direct worker file extraction fallback triggered:', err);
      // Fallback path: extract text locally and generate the exact requested question count via client fallback AI
      let extractedText = '';
      try {
        setOcrProgress({
          stage: 'analyzing',
          current: 0,
          total: pdfCount,
          percentage: 45,
          message: activeExtractionMode === 'generate'
            ? (isAr ? 'جاري الانتقال التلقائي: قراءة نص الملف محلياً وتوليد الأسئلة منه عبر المحرك الذكي...' : 'Fallback: Reading the file locally and generating questions from it via AI...')
            : (isAr ? 'جاري الانتقال التلقائي: قراءة نص الملف محلياً واستخراج كل الأسئلة الممكنة عبر المحرك الذكي...' : 'Fallback: Reading the file locally and extracting all possible questions via AI...')
        });

        if (uploadedFile && (uploadedFile.type === 'application/pdf' || uploadedFile.name.toLowerCase().endsWith('.pdf'))) {
          try {
            const pageTexts = await extractTextFromPdf(uploadedFile);
            extractedText = pageTexts.filter(Boolean).join('\n\n').trim();
            // Detached or reordered Arabic letters mean the text layer is unusable: never send it to the model.
            if (isUnreadableTextLayer(extractedText)) extractedText = '';
          } catch (pdfErr) {
            console.warn('Local PDF text extraction attempt notice:', pdfErr);
          }
        }

        // Provider overload (429/503) is a transient burst, not a dead end —
        // automatic spaced retries rescue most of these without any user action.
        const runFallbackGeneration = async (params: any) => {
          const delays = [0, 15000, 30000];
          let lastErr: any;
          for (let attempt = 0; attempt < delays.length; attempt++) {
            if (delays[attempt] > 0) {
              setOcrProgress(prev => prev ? {
                ...prev,
                message: isAr
                  ? `محرك التوليد مشغول بسبب الضغط؛ محاولة تلقائية ${attempt + 1} من ${delays.length} بعد لحظات...`
                  : `AI engine is busy under load; automatic retry ${attempt + 1} of ${delays.length} in a moment...`
              } : prev);
              await new Promise(resolve => setTimeout(resolve, delays[attempt]));
            }
            try {
              return await generateAndSaveQuiz(params);
            } catch (genErr: any) {
              lastErr = genErr;
              const genMsg = String(genErr?.message || genErr || '');
              const isTransient = /overloaded|rate limit|429|503|busy|timeout|timed out|unavailable/i.test(genMsg);
              if (!isTransient) throw genErr;
            }
          }
          throw lastErr;
        };

        let fallbackResult: any;
        // Every call that contributes questions to this draft, so the banner can describe the whole
        // of it instead of whichever call happened to run last.
        const fallbackCoverages: GenerationCoverage[] = [];
        const isPdfScan = Boolean(uploadedFile && (uploadedFile.type === 'application/pdf' || uploadedFile.name.toLowerCase().endsWith('.pdf')));
        if (extractedText && extractedText.length > 30 && !isPdfScan) {
          fallbackResult = await runFallbackGeneration({
            type: 'pasted_text',
            text: extractedText,
            customInstruction: fallbackInstruction || 'Generate questions only from the source document, preserve its language, and do not invent information.',
            totalQuestions: pdfCount,
            userId,
            creatorName,
            category: 'عام',
            persist: false,
          });
        } else if (isPdfScan && uploadedFile) {
          // Never fall back from the guarded scanned-PDF composer to extraction-jobs.
          // That worker path does not run the source grounding guard or semantic dedup.
          const dataUrl = await new Promise<string>((resolve, reject) => {
            const reader = new FileReader();
            reader.onerror = () => reject(new Error('تعذر قراءة ملف PDF.'));
            reader.onload = () => typeof reader.result === 'string' ? resolve(reader.result) : reject(new Error('تعذر قراءة ملف PDF.'));
            reader.readAsDataURL(uploadedFile);
          });
          // One pacer for the whole fallback run, for the same reason as the primary: the whole-file
          // read, every re-read and every page generation draw on one 8-a-minute budget, so a pacer
          // that only spaces the page loop leaves the budget spent before the first page is sent.
          const fallbackPacer = new PageRequestPacer();
          await fallbackPacer.beforeRequest();
          const fallbackOcr = await ocrAttachment({ name: uploadedFile.name, data: dataUrl.slice(dataUrl.indexOf(',') + 1), mimeType: 'application/pdf', visionProvider: 'cerebras' });
          if (fallbackOcr.failed.length || fallbackOcr.truncated) throw new Error('تعذر قراءة كل صفحات PDF كاملة للتحقق من الأسئلة.');
          const expectedPageNumbers = Array.from({ length: fallbackOcr.pages }, (_, index) => index + 1);
          const recoveredPageNumbers = [...fallbackOcr.text.matchAll(/^--- صفحة (\d+) ---$/gm)].map(match => Number(match[1]));
          if (recoveredPageNumbers.length !== fallbackOcr.pages || recoveredPageNumbers.some((page, index) => page !== expectedPageNumbers[index]) || fallbackOcr.text.split(/^--- صفحة \d+ ---$/m).slice(1).some(page => !page.trim())) {
            throw new Error('تعذر التحقق من اكتمال قراءة صفحات PDF؛ لم يتم إنشاء اختبار جزئي.');
          }
          // A scan is never composed as one whole file here either. Sent whole, its transcription
          // sections into dozens of parts, no browser request can finish that, and the run is spent
          // for nothing. The fallback reads it a page at a time, exactly like the primary path.
          if (outcomeIsRefusal(fallbackOcr)) {
            console.error(refusalRecord(fallbackOcr));
            throw new Error(OCR_REFUSAL_MESSAGE);
          }
          const fallbackPages = fallbackOcr.text.split(/^--- صفحة \d+ ---$/m).slice(1);
          let scanPages = fallbackPages.length ? fallbackPages : [fallbackOcr.text];
          // Same rule as the primary loop: a page whose reading lost its text is re-read as an image
          // before it is sent, because the route judges the paper signal on the page it is given.
          const fallbackReread = await rereadUnreadablePages({
            pages: scanPages,
            pageNumbers: scanPages.map((_, index) => index + 1),
            onReread: pageNumber => setOcrProgress(prev => prev ? { ...prev, message: isAr ? `إعادة قراءة الصفحة ${pageNumber} من ${scanPages.length} كصورة...` : `Re-reading page ${pageNumber} of ${scanPages.length} as an image...` } : prev),
            readPageAsImage: async pageNumber => {
              const rendered = await renderPdfPageImage(uploadedFile, pageNumber);
              await fallbackPacer.beforeRequest();
              const imageOcr = await ocrAttachment({ name: rendered.name, data: rendered.data, mimeType: rendered.mimeType, visionProvider: 'cerebras' });
              return imageOcr.text;
            },
          });
          scanPages = fallbackReread.pages;
          // The paper's own answer key, read from the band under the cards, same as the primary loop.
          const fallbackAnswerKey = await readAnswerKeyBands({
            pages: scanPages,
            pageNumbers: scanPages.map((_, index) => index + 1),
            readPageBand: async pageNumber => {
              const rendered = await renderPdfPageImage(uploadedFile, pageNumber, { fromFraction: ANSWER_KEY_BAND_FROM });
              await fallbackPacer.beforeRequest();
              const imageOcr = await ocrAttachment({ name: rendered.name, data: rendered.data, mimeType: rendered.mimeType, visionProvider: 'cerebras' });
              return imageOcr.text;
            },
          });
          scanPages = fallbackAnswerKey.pages;
          // Pages the primary loop already produced rows for are not read again. The fallback exists
          // for the pages it did not produce, and re-reading the rest is what put twenty-one rows into
          // p8's draft for a twelve-question paper.
          const fallbackScanKey = scanRunKey(uploadedFile);
          const pagesAlreadyRead = scanPagesWithRows(fallbackScanKey);
          const mergedScan: any = { title: '', description: '', questions: recordedScanRows(fallbackScanKey), warnings: [] as string[] };
          const fallbackBlocks: PageBlock[] = [];
          for (let scanIndex = 0; scanIndex < scanPages.length; scanIndex += 1) {
            // A page that is still empty after its re-read is named and skipped, not sent.
            if (!String(scanPages[scanIndex] || '').trim()) {
              skippedPageNotes.push(String(scanIndex + 1));
              continue;
            }
            // The ledger says what has been read; the paper says what still needs reading. A page the
            // primary half-read is in the ledger with a row or two, and skipping it on that basis is
            // what made a page group vanish from a run - and a different one each time, because which
            // pages the primary managed is not stable. A page whose numbered questions are not all
            // covered by the rows we already hold is read here, whatever the ledger claims. A page
            // with no numbering (an unnumbered essay page) has nothing to check, so it keeps the
            // ledger's rule.
            const pageQuestions = numberedQuestionLines(scanPages[scanIndex]);
            const pageCovered = pageQuestions.length
              ? uncoveredQuestions(pageQuestions, recordedScanRows(fallbackScanKey) as any[]).length === 0
              : (pagesAlreadyRead.has(scanIndex) || scanPageTextAlreadyRead(fallbackScanKey, scanPages[scanIndex]));
            if (pageCovered) {
              skippedPageNotes.push(String(scanIndex + 1));
              continue;
            }
            setOcrProgress(prev => prev ? { ...prev, percentage: 45 + Math.round((scanIndex / scanPages.length) * 50), message: isAr ? `قراءة الصفحة ${scanIndex + 1} من ${scanPages.length}...` : `Reading page ${scanIndex + 1} of ${scanPages.length}...` } : prev);
            await fallbackPacer.beforeRequest();
            try {
              const part = await withPageTimeout(generateQuizFromTranscription({
                transcription: `--- صفحة 1 ---\n${scanPages[scanIndex]}`,
                pageCount: 1,
                customInstruction: `${fallbackInstruction || 'Generate questions only from the source document, preserve its language, and do not invent information.'}\nغطِّ المحتوى كاملًا من هذه الصفحة، من دون تكرار أو معلومات خارج المصدر.`,
              }), `الصفحة ${scanIndex + 1}`);
              if (part.coverage) fallbackCoverages.push(part.coverage);
              if (!mergedScan.title && part.title) mergedScan.title = part.title;
              if (!mergedScan.description && part.description) mergedScan.description = part.description;
              if (Array.isArray(part.questions)) {
                // A page cannot yield more questions than it numbers; the cap keeps the page's own count.
                const capped = capRowsToPageNumbering<any>(part.questions, scanPages[scanIndex]);
                if (capped.capped) cappedFallbackPages.push(`${scanIndex + 1} (${capped.rows.length})`);
                // Same identity-then-letter order as the primary pass: badge by wording, answer
                // from the card's printed line or tick through the option's printed text.
                const identity = applyBadgeIdentity(capped.rows as any[], scanPages[scanIndex]);
                const letters = applyPrintedLetters(identity.rows, identity.blocks);
                fallbackBlocks.push(...identity.blocks);
                mergeExtractedRows(mergedScan.questions, letters.rows);
              }
            } catch (pageError) {
              mergedScan.warnings.push(`تعذر استخراج أسئلة الصفحة ${scanIndex + 1}: ${pageError instanceof Error ? pageError.message : String(pageError)}`);
            }
          }
          // The paper's printed key across the whole paper, only on badge-identified rows, with
          // each letter resolved through its card's printed option text where the card was read.
          const fallbackParsedKey = parseAnswerKeyTable(scanPages.join('\n\n'));
          const fallbackRowNumbers = (mergedScan.questions as any[]).map((question: any) => Number(question?.number)).filter((value: number) => Number.isInteger(value) && value > 0);
          const fallbackPrintedKey = fallbackParsedKey && numberingIsPaperWide(fallbackRowNumbers) ? fallbackParsedKey : null;
          const fallbackKeyReconcile = fallbackPrintedKey
            ? reconcileWithPrintedKey(mergedScan.questions as any[], fallbackPrintedKey.entries, (question: any, letter: number) => {
              const block = fallbackBlocks.find(entry => entry.number === Number(question?.number));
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
            : null;
          if (fallbackKeyReconcile) mergedScan.questions = fallbackKeyReconcile.questions;
          if (cappedFallbackPages.length) {
            mergedScan.warnings.push(`و${cappedFallbackPages.length} صفحة رجّعت أسئلة أكثر من عدد أسئلتها، فاحتفظنا بعددها: ${cappedFallbackPages.join('، ')}.`);
          }
          // A page the fallback never sent is a hole in the count, and the reader hears it here: the
          // banner is the only place a short paper is distinguishable from a short file.
          if (skippedPageNotes.length) {
            const named = [...new Set(skippedPageNotes)].sort((left, right) => Number(left) - Number(right));
            mergedScan.warnings.push(`الصفحة ${named.join('، ')} من ${scanPages.length} ما اتقريتش، فأسئلتها ناقصة من العدد ده.`);
          }
          if (!mergedScan.questions.length) throw new Error(mergedScan.warnings[0] || 'تعذر استخراج أسئلة من صفحات الملف.');
          fallbackResult = { title: mergedScan.title, description: mergedScan.description, quiz: mergedScan };
        } else if (uploadedFile && (uploadedFile.type === 'application/pdf' || uploadedFile.name.toLowerCase().endsWith('.pdf'))
          && (await renderPdfPagesToImageFiles(uploadedFile, isAr).then(async images => {
            if (!images.length) return false;
            let merged: any = null;
            const perBatch = pdfCount > 0 ? Math.max(1, Math.ceil(pdfCount / images.length)) : 0;
            for (let index = 0; index < images.length; index++) {
              setOcrProgress(prev => prev ? { ...prev, percentage: 50 + Math.round((index / images.length) * 45), message: isAr ? `الملف مصوّر؛ جاري قراءة الجزء ${index + 1} من ${images.length}...` : `Scanned file: reading part ${index + 1} of ${images.length}...` } : prev);
              const imageDataUrl = await new Promise<string>((resolve, reject) => {
                const reader = new FileReader();
                reader.onerror = () => reject(new Error('تعذر قراءة صفحة PDF.'));
                reader.onload = () => typeof reader.result === 'string' ? resolve(reader.result) : reject(new Error('تعذر قراءة صفحة PDF.'));
                reader.readAsDataURL(images[index]);
              });
              const pageOcr = await ocrAttachment({ name: images[index].name, data: imageDataUrl.slice(imageDataUrl.indexOf(',') + 1), mimeType: 'image/jpeg', visionProvider: 'cerebras' });
              if (pageOcr.failed.length || pageOcr.truncated || !pageOcr.text.trim()) throw new Error(`تعذر قراءة صفحة PDF ${index + 1} كاملة.`);
              const composed = await generateQuizFromTranscription({
                transcription: pageOcr.text,
                pageCount: pageOcr.pages,
                customInstruction: `${fallbackInstruction || 'Generate questions only from the source document, preserve its language, and do not invent information.'}\nغطِّ المحتوى كاملًا من هذه الصفحة، من دون تكرار أو معلومات خارج المصدر.`,
              });
              if (composed.coverage) fallbackCoverages.push(composed.coverage);
              const part = { title: composed.title, description: composed.description, quiz: composed };
              if (!merged) merged = part;
              else if (Array.isArray(part.quiz.questions)) mergeExtractedRows(merged.quiz.questions, part.quiz.questions);
            }
            fallbackResult = merged;
            return Boolean(merged);
          }))) {
          // fallbackResult was produced from the rendered pages.
        } else if (uploadedFile && (uploadedFile.type.startsWith('image/') || /\.(jpe?g|png|webp|gif|bmp)$/i.test(uploadedFile.name))) {
          // The fallback used to have no image branch at all: a clear educational infographic
          // fell into the final else and was blamed for being unclear without ever being read.
          // Read the image itself, then build questions from its content - apparatus labels,
          // flowcharts and ready-made Q&A included.
          const imageMimeType = uploadedFile.type.startsWith('image/')
            ? uploadedFile.type
            : (/\.png$/i.test(uploadedFile.name) ? 'image/png' : /\.webp$/i.test(uploadedFile.name) ? 'image/webp' : 'image/jpeg');
          const imageDataUrl = await new Promise<string>((resolve, reject) => {
            const reader = new FileReader();
            reader.onerror = () => reject(new Error(isAr ? 'تعذر فتح ملف الصورة من جهازك.' : 'Could not open the image file from your device.'));
            reader.onload = () => typeof reader.result === 'string' ? resolve(reader.result) : reject(new Error(isAr ? 'تعذر فتح ملف الصورة من جهازك.' : 'Could not open the image file from your device.'));
            reader.readAsDataURL(uploadedFile);
          });
          setOcrProgress(prev => prev ? { ...prev, percentage: 55, message: isAr ? 'جاري قراءة الصورة وبناء أسئلة من محتواها...' : 'Reading the image and building questions from its content...' } : prev);
          const imageOcr = await ocrAttachment({ name: uploadedFile.name, data: imageDataUrl.slice(imageDataUrl.indexOf(',') + 1), mimeType: imageMimeType, visionProvider: 'cerebras' });
          // A refusal is the service's, never the picture's: say so, and charge nothing.
          if (outcomeIsRefusal(imageOcr)) {
            console.error(refusalRecord(imageOcr));
            throw new Error(OCR_REFUSAL_MESSAGE);
          }
          if (imageOcr.failed.length || imageOcr.truncated) {
            throw new Error(isAr
              ? 'تعذر قراءة الصورة الآن: خدمة القراءة لم تُكمل الطلب. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة، جرّب تاني بعد شوية.'
              : 'The image could not be read right now: the reading service did not complete the request. No questions were created and no attempt was used; please try again shortly.');
          }
          // Only a genuinely empty read may be told the picture holds no clear study text.
          if (!imageOcr.text.trim()) {
            throw new Error(isAr
              ? 'لم نجد في هذه الصورة نصًا دراسيًا واضحًا نبني منه أسئلة. جرّب صورة أوضح وأقرب للصفحة، بإضاءة جيدة وبدون قصّ للنص. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة.'
              : 'We could not find clear study text in this image. Try a sharper, closer photo with good light and no cropped text. No questions were created and no attempt was used.');
          }
          extractedText = imageOcr.text;
          const composed = await generateQuizFromTranscription({
            transcription: imageOcr.text,
            pageCount: 1,
            customInstruction: `${fallbackInstruction || 'Generate questions only from the source document, preserve its language, and do not invent information.'}\nغطِّ محتوى الصورة كاملًا: العناوين، أسماء الأجهزة والأدوات، المخططات والجداول وخطواتها، وأي أسئلة جاهزة بإجاباتها كما هي، من دون تكرار أو معلومات خارج المصدر.`,
          });
          if (composed.coverage) fallbackCoverages.push(composed.coverage);
          if (!Array.isArray(composed.questions) || !composed.questions.length) {
            throw new Error(isAr
              ? 'قرينا الصورة، لكن محرك التوليد لم يرجع أي أسئلة منها. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة، جرّب تاني بعد شوية.'
              : 'We read the image, but the generation engine returned no questions from it. No questions were created and no attempt was used; please try again shortly.');
          }
          fallbackResult = { title: composed.title, description: composed.description, quiz: composed };
        } else {
          // Never turn a filename into a fake topic. If the source could not
          // be read locally, the worker/vision path must be retried with the
          // original file instead of generating unrelated questions.
          throw new Error(isAr ? 'تعذرت قراءة هذا الملف: الأرجح أنه PDF مصوّر أو بخط لا يُستخرج نصه بشكل صحيح. جرّب رفع صور واضحة للصفحات أو نسخة نصية من الملف. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة.' : 'This file could not be read: it is probably a scanned PDF or uses a font whose text cannot be extracted. Try clear page images or a text version. No questions were created and no attempt was used.');
        }

        if (fallbackResult?.quiz?.questions?.length > 0) {
          // The figures add their own questions, so the coverage is published after they are merged
          // and not before: a banner published one step early reported 16 while the editor held 23.
          const fallbackFigureCoverages = await appendFigureQuestions(fallbackResult, fallbackInstruction || '');
          // Same figure attachment as the primary path: this fallback composed its rows in
          // the browser too, so no worker job ever gave them their printed figures.
          if (uploadedFile && (uploadedFile.type === 'application/pdf' || uploadedFile.name.toLowerCase().endsWith('.pdf'))) {
            await attachPdfFiguresInBrowser(fallbackResult.quiz.questions, uploadedFile);
          }
          await prepareAndSolveExtractedQuiz(fallbackResult);
          const fallbackMerged = mergeGenerationCoverage(
            [...(fallbackCoverages.length ? fallbackCoverages : [fallbackResult?.quiz?.coverage]), ...fallbackFigureCoverages],
            fallbackResult.quiz.questions.length,
          );
          publishGenerationCoverage(fallbackMerged);
          fillGenericTitleAfterRun(title, fallbackResult.quiz.questions);
          return;
        }
      } catch (fallbackError: any) {
        surfaceDailyCap(fallbackError);
        console.warn('All file processing fallback paths failed:', fallbackError);
        if (fallbackError?.message) {
          err = fallbackError;
        }
      }

      // The file itself was read fine — only the AI engine refused. Never show
      // "corrupt file" in that case: hand the extracted text to the paste tab
      // so a single later click finishes the job.
      const rawFallbackMessage = String(err?.message || err || '');
      const isTransientGenerationError = /overloaded|rate limit|429|503|busy|timeout|timed out|unavailable|مشغول|الضغط|وقت لاحق/i.test(rawFallbackMessage);
      // The paste handoff is a generation door: an extraction run that hit a
      // busy engine is told so, never quietly turned into generation.
      if (activeExtractionMode === 'generate' && extractedText && extractedText.length > 30 && isTransientGenerationError) {
        const busyMessage = isAr
          ? `تمت قراءة الملف بنجاح (${extractedText.length} حرفاً) لكن محرك التوليد مشغول حالياً بسبب الضغط العالي. لصقنا نص الملف تلقائياً في صفحة «من نص» — عد بعد لحظات واضغط توليد وسيعمل مباشرة.`
          : `The file was read successfully (${extractedText.length} characters), but the AI engine is busy under heavy load. We pasted its text into the “From text” page — come back in a moment and press generate.`;
        setPastedText(extractedText);
        navigateCreate('text');
        refundFreeUse('file');
        setOcrError(busyMessage);
        setPasteError(busyMessage);
        setIsProcessingOcr(false);
        setOcrProgress(null);
        return;
      }

      const rawMsg = String(err?.message || err || '');
      const isAuthError = rawMsg.includes('سجّل الدخول') || rawMsg.includes('تسجيل الدخول') || rawMsg.toLowerCase().includes('login') || rawMsg.toLowerCase().includes('auth');
      const isNetworkError = rawMsg.includes('fetch') || rawMsg.includes('network') || rawMsg.includes('Failed to fetch') || rawMsg.includes('NetworkError');
      const isOverloadedError = rawMsg.includes('overloaded') || rawMsg.includes('rate limit') || rawMsg.includes('429') || rawMsg.includes('503') || rawMsg.includes('busy') || rawMsg.includes('مشغول') || rawMsg.includes('الضغط') || rawMsg.includes('وقت لاحق');

      let userFriendlyMessage = err?.message || fileProcessErrorMessage(activeExtractionMode, null, isAr);

      if (/lacks a valid text prompt/i.test(rawMsg)) {
        userFriendlyMessage = isAr
          ? 'تعذرت قراءة هذا الملف بشكل موثوق (الأرجح أن خطه أو جودة صفحاته لا تسمح بالقراءة). جرّب ملفًا أوضح أو صورًا واضحة للصفحات. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة.'
          : 'This file could not be read reliably (its font or page quality is too poor). Try a clearer file or sharper page images. No questions were created and no attempt was used.';
      }
      if (isAuthError) {
        userFriendlyMessage = isAr ? 'يجب تسجيل الدخول أولاً لاستخدام معالجة الملفات بالذكاء الاصطناعي.' : 'Please sign in first to use AI file processing.';
      } else if (isNetworkError) {
        userFriendlyMessage = isAr ? 'تعذر الاتصال بخادم الذكاء الاصطناعي. تحقق من اتصال الإنترنت وأعد المحاولة.' : 'Could not reach the AI server. Check your connection and retry.';
      } else if (isOverloadedError) {
        userFriendlyMessage = isAr ? 'المحرك الذكي مشغول حالياً بسبب الضغط العالي. أعد المحاولة بعد بضع ثوانٍ.' : 'The AI model is currently busy under heavy load. Please retry in a few seconds.';
      }

      if (/استخدامات الملفات المجانية|حد استخدام الملفات في باقتك/.test(rawMsg)) {
        setFileUses(0);
        localStorage.setItem('cosmo_limit_file_ocr', '0');
      } else {
        refundFreeUse('file');
      }
      // Honest, mode-specific wording: generation never shows extraction copy.
      setOcrError(fileProcessErrorMessage(activeExtractionMode, userFriendlyMessage, isAr));
      setIsProcessingOcr(false);
      setOcrProgress(null);
      return;
    }
  };

  // Call AI generative backend with batching loop
  const handleGenerateAiQuiz = async () => {
    // Generate is a fully independent mode: it always builds questions from the
    // typed topic. File processing lives in its own tab with its own buttons.
    if (!aiTopic.trim()) {
      setAiError('يرجى تحديد موضوع الاختبار لتوليد الأسئلة.');
      return;
    }
    if (isGenerating) return;

    // Enforce strict tier-based limits
    const isPaidPlan = userPlan === 'Gold' || userPlan === 'Diamond' || userPlan === 'Silver';
    if (!isPaidPlan && sentenceUses <= 0) {
      setShowPaywallSentence(true);
      return;
    }
    if (!isPaidPlan) {
      const nextVal = Math.max(0, sentenceUses - 1);
      setSentenceUses(nextVal);
      localStorage.setItem('cosmo_limit_sentence_ai', nextVal.toString());
    }
    const manualTitle = !aiNameLockedRef.current ? title.trim() : '';
    setIsGeneratingAi(true);
    setAiError(null);

    const typePromptSuffix = `\n\n${buildQuestionTypeInstruction(preferredQuestionTypes, isAr)}`;

    try {
      const result = await generateAndSaveQuiz({
        type: 'topic',
        topic: aiTopic.trim() + typePromptSuffix,
        totalQuestions: aiCount,
        userId,
        creatorName,
        category: 'عام',
      });

      // A name he typed wins; the AI name only fills a locked/empty field,
      // after generation, and then unlocks for hand editing.
      setTitle(manualTitle || result.title);
      if (aiNameLockedRef.current) setAiNameLocked(false);
      setDescription(result.description);
      setQuestions(
        result.quiz.questions.map((q: any, i: number) => ({
          ...q,
          id: q.id || `q-ai-${i}-${Date.now()}`
        }))
      );
      setAiSavedQuizId(result.quiz.id);

      goToEditor(); // Switch to manual to view and edit!
      setAiTopic('');
    } catch (err: any) {
      console.error(err);
      refundFreeUse('sentence');
      const msg = err?.message || '';
      const isAuthError = msg.includes('سجّل الدخول') || msg.includes('تسجيل الدخول') || msg.toLowerCase().includes('login') || msg.toLowerCase().includes('auth');
      const isNetworkError = msg.includes('fetch') || msg.includes('network') || msg.includes('Failed to fetch') || msg.includes('NetworkError');
      setAiError(
        isAuthError
          ? (isAr ? 'يجب تسجيل الدخول أولاً لاستخدام التوليد الذكي.' : 'Please sign in first to use AI generation.')
          : isNetworkError
            ? (isAr ? 'تعذر الاتصال بخادم الذكاء الاصطناعي. تحقق من اتصال الإنترنت وأعد المحاولة.' : 'Could not reach the AI server. Check your connection and retry.')
            : (msg || 'عذراً، حدث خطأ في محرك الذكاء الاصطناعي.')
      );
    } finally {
      setIsGeneratingAi(false);
    }
  };

  // Generate quiz from pasted textbook / PDF raw text content in consecutive batches
  const handleGenerateFromPastedText = async () => {
    if (!pastedText.trim()) {
      setPasteError('يرجى لصق نصوص دراسية أو فقرات من الملف أولاً.');
      return;
    }
    if (isGenerating) return;

    const isPaidPlan = userPlan === 'Gold' || userPlan === 'Diamond' || userPlan === 'Silver';
    if (!isPaidPlan && bookUses <= 0) {
      setShowPaywallBook(true);
      return;
    }
    if (!isPaidPlan) {
      const nextVal = Math.max(0, bookUses - 1);
      setBookUses(nextVal);
      localStorage.setItem('cosmo_limit_book_paste', nextVal.toString());
    }
    const manualTitle = !aiNameLockedRef.current ? title.trim() : '';
    setIsGeneratingPaste(true);
    setPasteError(null);

    try {
      const result = await generateAndSaveQuiz({
        type: 'pasted_text',
        // The pasted text may be the English fallback of an uploaded file;
        // keep UI language out of the generation prompt so source language wins.
        text: `${pastedText.trim()}\n\n${buildQuestionTypeInstruction(preferredQuestionTypes, false)}`,
        totalQuestions: pasteCount,
        userId,
        creatorName,
        category: 'عام',
      });

      setTitle(manualTitle || result.title);
      if (aiNameLockedRef.current) setAiNameLocked(false);
      setDescription(result.description);
      setQuestions(
        result.quiz.questions.map((q: any, i: number) => ({
          ...q,
          id: q.id || `q-paste-${i}-${Date.now()}`
        }))
      );
      setAiSavedQuizId(result.quiz.id);

      goToEditor(); // Switch to manual to view and edit!
      setPastedText('');
    } catch (err: any) {
      console.error(err);
      refundFreeUse('book');
      setPasteError(err.message || 'عذراً، حدث خطأ أثناء معالجة النص بالذكاء الاصطناعي.');
    } finally {
      setIsGeneratingPaste(false);
    }
  };

  // Question manipulation helpers
  // Once handleGenerateAiQuiz/handleGenerateFromPastedText/direct-file generation
  // auto-saves a quiz, we switch to "manual" mode so the user can review/edit it.
  // But quizToEdit is a prop (only set when the parent explicitly opened an
  // *existing* quiz for editing) — it stays null here, so without this state
  // handlePublishQuiz's "حفظ" button would fall into the create-new branch and
  // insert a second, duplicate quiz for the exact same content.
  const [aiSavedQuizId, setAiSavedQuizId] = React.useState<string | null>(null);
  const [dedupStatus, setDedupStatus] = React.useState<string | null>(null);
  // Rows the client removed after the worker returned them, said out loud instead of a quiet smaller
  // number. Cleared whenever a run produces no drops.
  const [rowsDroppedNotice, setRowsDroppedNotice] = React.useState<string | null>(null);

  const persistExtractedDraftIfActive = (nextQuestions: Question[]) => {
    if (!extractedDraftActiveRef.current) return;
    const metadata = extractedDraftMetaRef.current;
    saveExtractedQuizDraft({
      ownerId: draftOwnerId,
      title,
      description,
      category,
      timeLimit,
      questions: nextQuestions,
      fileName: metadata?.fileName || extractedAttachmentRef.current?.name || uploadedFile?.name || 'ملف مستخرج سابق',
      fileType: metadata?.fileType || (fileType === 'image' ? 'image' : fileType === 'pdf' ? 'pdf' : 'document'),
    });
  };

  const handleAutoDeduplicate = () => {
    const seen = new Set<string>();
    const uniqueQuestions = questions.filter(q => {
      const cleanText = q.text.trim().toLowerCase();
      if (!cleanText) return true;
      if (seen.has(cleanText)) return false;
      seen.add(cleanText);
      return true;
    });

    const diff = questions.length - uniqueQuestions.length;
    if (diff > 0) {
      setQuestions(uniqueQuestions);
      persistExtractedDraftIfActive(uniqueQuestions);
      setDedupStatus(`تمت تصفية وحذف ${diff} سؤال مكرر بنجاح! `);
    } else {
      setDedupStatus(`مسودتك خالية تماماً من أي أسئلة مكررة! `);
    }
    setTimeout(() => {
      setDedupStatus(null);
    }, 4000);
  };

  const handleAddQuestion = () => {
    const nextQuestions: Question[] = [
      ...questions,
      {
        id: `q-manual-${questions.length}-${Date.now()}`,
        type: 'mcq',
        text: '',
        options: ['', '', '', ''],
        correctIndex: 0,
        explanation: ''
      } as Question
    ];
    setQuestions(nextQuestions);
    persistExtractedDraftIfActive(nextQuestions);
  };

  const handleDeleteQuestion = (index: number) => {
    if (questions.length === 1) return;
    const nextQuestions = questions.filter((_, i) => i !== index);
    setQuestions(nextQuestions);
    persistExtractedDraftIfActive(nextQuestions);
  };

  const syncManualVerificationState = (next: Question[]) => {
    if (!manualSolveOnlyNotice && !postExtractionSolvePending) return;
    const invalidQuestions = getInvalidQuizQuestions(next);
    if (invalidQuestions.length === 0) {
      setVerifiedQuestionsCount(next.length);
      setManualSolveOnlyNotice(null);
      setPostExtractionSolvePending(false);
      setSaveError(null);
    } else {
      setVerifiedQuestionsCount(countVerifiedQuizQuestions(next) > 0 ? countVerifiedQuizQuestions(next) : null);
    }
  };

  const handleQuestionChange = (index: number, updated: Partial<Question>) => {
    const next = [...questions];
    next[index] = { ...next[index], ...updated } as Question;
    setQuestions(next);
    syncManualVerificationState(next);
    persistExtractedDraftIfActive(next);
  };

  const handleOptionChange = (qIndex: number, optIndex: number, val: string) => {
    const next = [...questions];
    const q = next[qIndex];
    const opts = [...q.options];
    opts[optIndex] = val;
    next[qIndex] = { ...q, options: opts };
    setQuestions(next);
    syncManualVerificationState(next);
    persistExtractedDraftIfActive(next);
  };

  // AI solve for unsolved/doubtful rows only. Results are proposals the
  // member accepts or rejects; a confirmed answer is never overwritten
  // silently. Requests go through askAI -> gateway agent pool (IDs +
  // isolation + plan limits server-side); refusal charges nothing.
  const [aiSolveProposals, setAiSolveProposals] = React.useState<Map<number, AiSolveProposal>>(new Map());
  const [aiSolveBusy, setAiSolveBusy] = React.useState(false);
  const [aiSolveProgress, setAiSolveProgress] = React.useState('');
  const aiSolveTargetIndexes = aiSolveTargets(questions as any);
  const handleAiSolve = async () => {
    const targets = aiSolveTargets(questions as any);
    if (!targets.length || aiSolveBusy) return;
    setAiSolveBusy(true);
    const found = new Map<number, AiSolveProposal>();
    try {
      for (let start = 0; start < targets.length; start += 5) {
        const batch = targets.slice(start, start + 5).map(index => ({ index, question: questions[index] as any }));
        setAiSolveProgress(`بيحل ${Math.min(start + 5, targets.length)} من ${targets.length} سؤال…`);
        const { text } = await askAI(buildAiSolvePrompt(batch), {
          currentPage: 'quiz-creator-ai-solve',
          expectedAnswerCount: batch.length,
          systemInstruction: 'Strict answer solver. Return only the requested JSON. Omit any question you cannot determine; never guess.',
        });
        parseAiSolveProposals(text, batch).forEach((v, k) => found.set(k, v));
      }
      setAiSolveProposals(found);
      setAiSolveProgress(found.size
        ? `الذكاء الاصطناعي اقترح حل ${found.size} من ${targets.length} سؤال. راجع كل اقتراح واقبله أو ارفضه.`
        : 'الذكاء الاصطناعي ما قدرش يحل الأسئلة دي بثقة، فما اتغيّرش أي إجابة.');
    } catch {
      setAiSolveProgress('تعذّر الحل بالذكاء الاصطناعي دلوقتي، وما اتغيّرش أي إجابة. جرّب تاني.');
    } finally { setAiSolveBusy(false); }
  };
  const acceptAiSolve = (indexes: number[]) => {
    // Accepting is the review itself: applyAiSolveProposals clears the
    // doubtful flags, so counts/chips/button recompute from `next` at once
    // and the cleared state is what persistExtractedDraftIfActive saves.
    const next = applyAiSolveProposals(questions as any, aiSolveProposals, indexes) as Question[];
    setQuestions(next);
    persistExtractedDraftIfActive(next);
    setAiSolveProposals(prev => { const m = new Map(prev); indexes.forEach(i => m.delete(i)); return m; });
  };
  const rejectAiSolve = (indexes: number[]) =>
    setAiSolveProposals(prev => { const m = new Map(prev); indexes.forEach(i => m.delete(i)); return m; });

  // Publish or Update Quiz in database
  const handlePublishQuiz = async (
    questionsOverride?: Question[],
    metadataOverride?: { title?: string; description?: string },
    options?: { keepCreatorOpen?: boolean; skipPreview?: boolean },
  ): Promise<boolean> => {
    const effectiveTitle = metadataOverride?.title ?? title;
    const effectiveDescription = metadataOverride?.description ?? description;
    const questionsToSave = questionsOverride ?? questions;
    if (!effectiveTitle.trim()) {
      setSaveError('يرجى تحديد عنوان جذاب للاختبار.');
      return false;
    }

    const invalidQuestion = questionsToSave.some(q => !q.text.trim());
    if (invalidQuestion) {
      setSaveError('يرجى التأكد من كتابة نص الأسئلة بالكامل.');
      return false;
    }

    setIsSaving(true);
    setSaveError(null);

    try {
      // One mapping for the preview and the save, in a lib so the provenance test can walk it.
      const sanitizedQuestions = sanitizeQuestionsForSave(questionsToSave);

      const unresolvedQuestions = getInvalidQuizQuestions(sanitizedQuestions);
      if (unresolvedQuestions.length > 0) {
        const questionNumbers = unresolvedQuestions.slice(0, 5).map(({ index }) => index + 1).join('، ');
        setSaveError(`لا يمكن الحفظ بعد: يوجد ${unresolvedQuestions.length} سؤال غير مكتمل أو بدون إجابة مؤكدة (أرقام: ${questionNumbers}${unresolvedQuestions.length > 5 ? '…' : ''}). حدّد الإجابات الخضراء أو أكمل الخيارات الفارغة أولًا.`);
        setIsSaving(false);
        return;
      }

      if (!options?.skipPreview) {
        setPreviewDraft({ title: effectiveTitle.trim(), description: effectiveDescription.trim(), questions: sanitizedQuestions as Question[] });
        previewOpenedRef.current = true;
        setIsSaving(false);
        // Publishing must never be silent. If the preview does not actually appear, say so with a
        // retry instead of leaving a button that looks like it ignored the click.
        window.setTimeout(() => {
          if (typeof document === 'undefined') return;
          if (document.querySelector('[data-quiz-preview-modal]')) return;
          setSaveError(isAr
            ? 'ضغطت نشر لكن صفحة المعاينة مافتتحتش. اضغط «حاول تاني» أو احفظ مباشرة.'
            : 'Publish was pressed but the preview did not open. Use Retry, or save directly.');
        }, 1_200);
        return false;
      }
      // A failed AI pass is only an advisory state once the user has explicitly
      // reviewed every answer. The structural validation above remains mandatory.
      if (manualSolveOnlyNotice) {
        setManualSolveOnlyNotice(null);
        setPostExtractionSolvePending(false);
        setVerifiedQuestionsCount(sanitizedQuestions.length);
      }

      await persistQuestionImages(userId, sanitizedQuestions);

      let savedQuiz: any;
      const effectiveEditId = quizToEdit?.id || aiSavedQuizId;
      if (effectiveEditId) {
        // Update Firestore database
        await updateQuiz(effectiveEditId, {
          title: effectiveTitle.trim(),
          description: effectiveDescription.trim(),
          creatorId: userId,
          // A profile row that never arrived must not stop a save: the quiz is the work, the name is
          // a label, and the account id is what ties it to its owner.
          creatorName: creatorName.trim() || 'معلم',
          questions: sanitizedQuestions,
          timeLimit: timeLimit,
          category: category,
          essayGradingMode: essayGradingMode,
          distributionRouting: distributionRouting,
          classroomId: distributionRouting === 'classroom' ? selectedClassroomId : null
        });
        savedQuiz = { id: effectiveEditId, title: effectiveTitle.trim() };
      } else {
        // Create new quiz in Firestore
        savedQuiz = await createQuiz({
          title: effectiveTitle.trim(),
          description: effectiveDescription.trim(),
          creatorId: userId,
          // A profile row that never arrived must not stop a save: the quiz is the work, the name is
          // a label, and the account id is what ties it to its owner.
          creatorName: creatorName.trim() || 'معلم',
          questions: sanitizedQuestions,
          timeLimit: timeLimit,
          category: category,
          essayGradingMode: essayGradingMode,
          distributionRouting: distributionRouting,
          classroomId: distributionRouting === 'classroom' ? selectedClassroomId : null
        });
      }

      // Auto-dispatch back into the classroom's encrypted feed if classroomId is present
      const targetClassroomId = distributionRouting === 'classroom' ? (selectedClassroomId || searchParams.get('classroomId')) : null;
      if (targetClassroomId && savedQuiz && savedQuiz.id) {
        try {
          const embedText = `[QUIZ_EMBED:${savedQuiz.id}:${effectiveTitle.trim()}]`;
          const cipher = await encryptMessage(embedText, targetClassroomId);

          // Post message to classroom E2EE chat
          await supabase.from('classroom_messages').insert({
            classroom_id: targetClassroomId,
            sender_id: userId,
            sender_name: userName,
            sender_photo: null,
            encrypted_text: cipher
          });

          // Notification logic handled natively/locally
          console.log('Classroom notification triggered');
        } catch (e) {
          console.error("Failed to automatically dispatch quiz to classroom:", e);
        }
      }

      // A successfully saved quiz no longer needs either kind of local draft.
      clearExtractedQuizDraft(draftOwnerId);
      const finishedJobId = getRememberedExtractionJobId();
      if (finishedJobId) clearRememberedExtractionJobId(finishedJobId);
      extractedDraftActiveRef.current = false;
      extractedDraftMetaRef.current = null;
      try {
        localStorage.removeItem(getQuizCreatorDraftKey(draftOwnerId));
      } catch {
        // Ignore storage restrictions; the persisted quiz is already safe.
      }

      if (options?.keepCreatorOpen) {
        // Post-extraction solving has just produced the result the user needs
        // to inspect. Keep the verified editor state mounted instead of
        // clearing it or navigating to the quiz list.
        setAiSavedQuizId(savedQuiz?.id || null);
        setTitle(effectiveTitle);
        setDescription(effectiveDescription);
        setQuestions(sanitizedQuestions as Question[]);
        onQuizCreated({ keepCreatorOpen: true, quizId: savedQuiz?.id });
        return true;
      }

      // Reset values for the ordinary manual publish flow.
      setAiSavedQuizId(null);
      setTitle('');
      setDescription('');
      setTimeLimit(0);
      setCategory('عام');
      setVerifiedQuestionsCount(null);
      lastSolvedQuestionsRef.current = [];
      setQuestions([
        {
          id: 'q-initial-0',
          type: 'mcq',
          text: '',
          options: ['', '', '', ''],
          correctIndex: 0,
          explanation: ''
        }
      ]);

      onQuizCreated();
      return true;
    } catch (err: any) {
      console.error(err);
      setSaveError(err.message || 'عذراً، فشل حفظ أو تحديث الاختبار في قاعدة البيانات.');
      return false;
    } finally {
      setIsSaving(false);
    }
  };

  const handleConfirmManualAnswersAndSave = async () => {
    const invalidQuestions = getInvalidQuizQuestions(questions);
    if (invalidQuestions.length > 0) {
      const questionNumbers = invalidQuestions.slice(0, 5).map(({ index }) => index + 1).join('، ');
      setSaveError(`لا يمكن اعتماد التصحيح اليدوي بعد: يوجد ${invalidQuestions.length} سؤال يحتاج إجابة أو خيارًا مكتملًا (أرقام: ${questionNumbers}${invalidQuestions.length > 5 ? '…' : ''}).`);
      return;
    }

    setIsManuallyConfirmingAnswers(true);
    setSaveError(null);
    setManualSolveOnlyNotice(null);
    setPostExtractionSolvePending(false);
    setVerifiedQuestionsCount(questions.length);
    saveExtractedQuizDraft({
      ownerId: draftOwnerId,
      title,
      description,
      category,
      timeLimit,
      questions,
      fileName: extractedAttachmentRef.current?.name || uploadedFile?.name || 'ملف مستخرج سابق',
      fileType: fileType || 'document',
    });
    try {
      await handlePublishQuiz();
    } finally {
      setIsManuallyConfirmingAnswers(false);
    }
  };

  const incompleteQuestions = getInvalidQuizQuestions(questions);

  const scrollToIncompleteQuestion = (index: number) => {
    setShowIncompleteQuestions(false);
    window.requestAnimationFrame(() => {
      document.getElementById(`quiz-question-${index}`)?.scrollIntoView({ behavior: 'smooth', block: 'center' });
    });
  };

  const overlayProgress = isProcessingOcr ? ocrProgress : generationProgress;
  const overlayFallbackTotal = isProcessingOcr
    ? Math.max(1, pdfCount, questions.filter(question => question.text.trim()).length)
    : (isGeneratingAi ? aiCount : isGeneratingPaste ? pasteCount : 10);

  return (
    <>
      {/* The way out when the reader cannot read the file: hand the prompt out, take the result back. */}
      {previewDraft && (
        <OverlayPortal>
          <div data-quiz-preview-modal="1" className="dark fixed inset-0 z-[10020] flex items-center justify-center overflow-y-auto bg-slate-950/85 p-3 backdrop-blur-xl sm:p-6" dir={isAr ? 'rtl' : 'ltr'}>
            <div className="my-auto flex max-h-[94dvh] w-full max-w-5xl flex-col overflow-hidden rounded-[32px] border border-[#2AC3BB]/35 bg-[#07171d] text-white shadow-[0_0_80px_rgba(0,116,114,0.35)]">
              <div className="flex shrink-0 items-center justify-between gap-4 border-b border-white/10 bg-gradient-to-l from-[#007472]/30 via-[#007472]/15 to-transparent px-5 py-4 sm:px-7">
                <div>
                  <h2 className="mt-1 text-xl font-black text-white sm:text-2xl drop-shadow-sm">معاينة الاختبار قبل الحفظ</h2>
                  <p className="mt-1 text-xs font-medium text-slate-300">راجع الأسئلة والإجابات، ثم اعتمد الاختبار أو ارجع للتعديل.</p>
                </div>
                <button type="button" onClick={() => setPreviewDraft(null)} className="rounded-2xl border border-white/20 bg-white/5 px-4 py-2 text-xs font-black text-white transition hover:bg-white/15">إغلاق</button>
              </div>
              <div className="grid shrink-0 grid-cols-2 gap-3 border-b border-white/10 bg-black/20 p-4 sm:grid-cols-4 sm:px-7">
                <div className="rounded-2xl border border-white/10 bg-white/[0.06] p-3.5 backdrop-blur-md shadow-inner"><span className="block text-xs font-bold text-slate-300">العنوان</span><BidiText as="strong" className="mt-1 block truncate text-right text-sm font-extrabold text-white">{previewDraft.title}</BidiText></div>
                <div className="rounded-2xl border border-white/10 bg-white/[0.06] p-3.5 backdrop-blur-md shadow-inner"><span className="block text-xs font-bold text-slate-300">عدد الأسئلة</span><strong className="mt-1 block text-xl font-black text-[#2AC3BB]">{previewDraft.questions.length}</strong></div>
                <div className="rounded-2xl border border-white/10 bg-white/[0.06] p-3.5 backdrop-blur-md shadow-inner"><span className="block text-xs font-bold text-slate-300">اختيار من متعدد</span><strong className="mt-1 block text-xl font-black text-cyan-300">{previewDraft.questions.filter(q => q.type === 'mcq').length}</strong></div>
                <div className="rounded-2xl border border-white/10 bg-white/[0.06] p-3.5 backdrop-blur-md shadow-inner"><span className="block text-xs font-bold text-slate-300">مقالي / صح وخطأ</span><strong className="mt-1 block text-xl font-black text-amber-300">{previewDraft.questions.filter(q => q.type !== 'mcq').length}</strong></div>
              </div>
              <div className="min-h-0 flex-1 space-y-3.5 overflow-y-auto p-4 sm:p-7">
                {previewDraft.questions.map((question, index) => {
                  const hasAnswer = question.type === 'essay'
                    ? Boolean(question.correctAnswer?.trim())
                    : (typeof question.correctIndex === 'number' && question.correctIndex >= 0 && (question.type !== 'mcq' || Boolean(question.options?.[question.correctIndex]?.trim())));
                  return (
                    <article key={question.id || index} className="rounded-2xl border border-white/15 bg-white/[0.05] p-5 shadow-lg transition hover:border-[#2AC3BB]/50 hover:bg-white/[0.07]">
                      <div className="flex items-start gap-3">
                        <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-xl border border-[#2AC3BB]/40 bg-[#2AC3BB]/20 text-xs font-black text-[#2AC3BB] shadow-[0_0_12px_rgba(42,195,187,0.25)]">{index + 1}</span>
                        <div className="min-w-0 flex-1">
                          <div className="mb-2.5 flex flex-wrap items-center gap-2">
                            <span className="rounded-full border border-white/15 bg-white/10 px-3 py-1 text-xs font-extrabold text-slate-200">{question.type === 'mcq' ? 'اختيار من متعدد' : question.type === 'tf' ? 'صح / خطأ' : 'مقالي'}</span>
                            <span
                              title={answerProvenance(question) === 'confirmed'
                                ? (answerCorrectedByAudit(question)
                                  ? (isAr ? 'صحّحت المراجعة الإجابة مقابل الملف: الخيار الصحيح تغيّر بعد مراجعة المحرك للنص.' : 'The audit corrected this answer against the file: the correct option changed when the engine checked it against the source.')
                                  : (isAr ? 'الإجابة مقروءة من الملف نفسه: علامة أو مفتاح أو جدول إجابات.' : 'The answer was read from the file itself: a mark, a printed key or a key table.'))
                                : answerProvenance(question) === 'model'
                                  ? (isAr ? 'الإجابة من قراءة المحرك وليست من الملف. راجعها قبل النشر.' : 'The answer came from the engine reading, not from the file. Check it before publishing.')
                                  : (isAr ? 'مفيش إجابة موثوقة لهذا السؤال.' : 'There is no answer to trust for this question.')}
                              className={`rounded-full border px-3 py-1 text-xs font-extrabold ${answerProvenance(question) === 'confirmed' ? 'border-emerald-400/40 bg-emerald-500/20 text-emerald-300' : answerProvenance(question) === 'model' ? 'border-amber-400/40 bg-amber-500/20 text-amber-300' : 'border-rose-400/40 bg-rose-500/20 text-rose-300'}`}
                            >
                              {answerProvenance(question) === 'confirmed'
                                ? (isAr ? 'إجابة مؤكدة من الملف' : 'Confirmed from the file')
                                : answerProvenance(question) === 'model'
                                  ? (isAr ? 'إجابة من المحرك — راجعها' : 'Engine answer — check it')
                                  : (isAr ? 'يحتاج مراجعة' : 'Needs review')}
                            </span>
                          </div>
                          <BidiText as="p" className="whitespace-pre-wrap text-right text-base font-extrabold leading-8 text-white">{cleanQuizText(question.text)}</BidiText>
                          {question.type === 'mcq' && (
                            <div className="mt-3.5 grid gap-2.5 sm:grid-cols-2">
                              {(question.options || []).map((option, optionIndex) => (
                                <div
                                  key={optionIndex}
                                  className={`rounded-xl border px-3.5 py-2.5 text-right text-xs transition ${
                                    optionIndex === question.correctIndex
                                      ? 'border-emerald-400/70 bg-emerald-500/20 text-emerald-100 font-bold shadow-[0_0_16px_rgba(16,185,129,0.2)]'
                                      : 'border-white/15 bg-white/[0.05] text-slate-200 hover:bg-white/10'
                                  }`}
                                >
                                  <span dir="ltr" className={`inline-block mx-1.5 font-black ${optionIndex === question.correctIndex ? 'text-emerald-300' : 'text-[#2AC3BB]'}`}>
                                    {String.fromCharCode(65 + optionIndex)}.
                                  </span>
                                  <BidiText>{cleanQuizText(option) || 'خيار فارغ'}</BidiText>
                                </div>
                              ))}
                            </div>
                          )}
                          {question.type === 'essay' && (
                            <div className="mt-3.5 rounded-2xl border border-amber-300/35 bg-amber-400/10 p-3.5">
                              <label className="mb-2 block text-xs font-black text-amber-200">الإجابة النموذجية (اختياريًا إذا لم تكن موجودة في الملف)</label>
                              <textarea
                                value={question.correctAnswer || ''}
                                onChange={(event) => setPreviewDraft(previous => previous ? {
                                  ...previous,
                                  questions: previous.questions.map((item, itemIndex) => itemIndex === index
                                    ? { ...item, correctAnswer: event.target.value }
                                    : item),
                                } : previous)}
                                rows={3}
                                placeholder="اكتب الإجابة النموذجية هنا، أو اتركها فارغة للتصحيح اليدوي..."
                                aria-label={`الإجابة النموذجية للسؤال ${index + 1}`}
                                dir="auto"
                                className="w-full resize-y rounded-xl border border-white/20 bg-black/40 px-3.5 py-2.5 text-right text-sm leading-6 text-white outline-none placeholder:text-slate-400 focus:border-amber-300/80 focus:ring-2 focus:ring-amber-300/30 [unicode-bidi:plaintext]"
                              />
                            </div>
                          )}
                          {question.explanation && <p className="mt-3.5 border-t border-white/10 pt-3 text-xs leading-6 text-slate-300 font-medium"><strong className="text-white font-bold">الشرح:</strong> <BidiText>{question.explanation}</BidiText></p>}
                        </div>
                      </div>
                    </article>
                  );
                })}
              </div>
              <div className="flex shrink-0 flex-col-reverse gap-3 border-t border-white/10 bg-black/30 p-4 sm:flex-row sm:justify-between sm:px-7">
                <button type="button" onClick={() => setPreviewDraft(null)} className="rounded-2xl border border-white/20 bg-white/5 px-6 py-3.5 text-sm font-black text-white transition hover:bg-white/15">العودة للتعديل</button>
                <button type="button" onClick={async () => { const draft = previewDraft; const saved = await handlePublishQuiz(draft.questions, { title: draft.title, description: draft.description }, { skipPreview: true }); if (saved) setPreviewDraft(null); }} disabled={isSaving} className="rounded-2xl bg-[#EE8361] px-7 py-3.5 text-sm font-black text-[#14100c] shadow-xl shadow-[#EE8361]/35 transition hover:brightness-110 active:scale-[0.98] disabled:opacity-50">اعتماد وحفظ الاختبار</button>
              </div>
            </div>
          </div>
        </OverlayPortal>
      )}
      {showResumeExtractedDraft && pendingExtractedDraft && !resumePromptAnswered && wizardStep === 1 && !questions.some(question => String(question.text || '').trim()) && (
        <OverlayPortal>
          <div className="fixed inset-0 z-[10001] flex items-center justify-center overflow-y-auto bg-slate-950/80 p-4 backdrop-blur-md" role="dialog" aria-modal="true" dir={isAr ? 'rtl' : 'ltr'}>
            <div className="uipro-glass-surface w-full max-w-md rounded-[28px] border border-white/60 dark:border-white/10 bg-white/85 dark:bg-slate-900/85 backdrop-blur-2xl p-6 text-center shadow-2xl sm:p-8">
              <div className="mx-auto mb-5 flex h-16 w-16 items-center justify-center rounded-2xl bg-[#007472]/10 dark:bg-[#2AC3BB]/10 text-[#007472] dark:bg-[#007472]/15 dark:bg-[#2AC3BB]/15 dark:text-[#2AC3BB]">
                <FileText className="h-8 w-8" />
              </div>
              <h2 className="text-xl font-black text-slate-900 dark:text-white">
                {isAr ? 'هل تريد استكمال هذا الاختبار؟' : 'Do you want to continue this quiz?'}
              </h2>
              <p className="mt-3 text-sm leading-7 text-slate-600 dark:text-slate-300">
                {isAr
                  ? `تم العثور على ${pendingExtractedDraft.questions.length} سؤالًا مستخرجًا من ملف «${pendingExtractedDraft.fileName}». يمكنك استكمال مراجعتها أو مسحها والبدء من جديد.`
                  : `${pendingExtractedDraft.questions.length} extracted questions from “${pendingExtractedDraft.fileName}” were found. You can continue reviewing them or clear them and start over.`}
              </p>
              <button
                type="button"
                onClick={() => setShowExtractedDraftPreview((open) => !open)}
                aria-expanded={showExtractedDraftPreview}
                className="mt-4 inline-flex min-h-9 items-center gap-2 rounded-xl border border-[#007472]/25 bg-[#007472]/5 px-3.5 py-2 text-xs font-black text-[#007472] transition hover:bg-[#007472]/10 dark:border-[#2AC3BB]/30 dark:bg-[#2AC3BB]/10 dark:text-[#2AC3BB]"
              >
                <Eye className="h-4 w-4" />
                <span>
                  {showExtractedDraftPreview
                    ? (isAr ? 'إخفاء الأسئلة' : 'Hide the questions')
                    : (isAr ? 'اعرض الأسئلة قبل أن تقرر' : 'Preview the questions first')}
                </span>
              </button>
              {showExtractedDraftPreview && (
                <ol className="mt-3 max-h-64 space-y-2 overflow-y-auto rounded-2xl border border-slate-200/70 bg-white/70 p-3 text-start text-xs leading-6 text-slate-700 dark:border-white/10 dark:bg-slate-950/40 dark:text-slate-200">
                  {pendingExtractedDraft.questions.map((question, index) => (
                    <li key={index} className="flex gap-2">
                      <span className="shrink-0 font-black text-[#007472] dark:text-[#2AC3BB]">{index + 1}.</span>
                      <span className="min-w-0 break-words">
                        {String(question.text || '').slice(0, 160) || (isAr ? '(سؤال بلا نص)' : '(question without text)')}
                      </span>
                    </li>
                  ))}
                </ol>
              )}
              <div className="mt-6 grid gap-3 sm:grid-cols-2">
                <button type="button" onClick={handleResumeExtractedDraft} className="min-h-11 rounded-xl bg-[#EE8361] px-4 py-3 text-sm font-black text-[#14100c] shadow-md shadow-[#EE8361]/25 transition hover:brightness-110 focus:outline-none focus:ring-2 focus:ring-[#EE8361]">
                  {isAr ? 'نعم، استكمال الاختبار' : 'Yes, continue'}
                </button>
                <button type="button" onClick={handleDiscardExtractedDraft} className="min-h-11 rounded-xl border border-rose-200 bg-rose-50 px-4 py-3 text-sm font-black text-rose-700 transition hover:bg-rose-100 focus:outline-none focus:ring-2 focus:ring-rose-400 dark:border-rose-900/60 dark:bg-rose-950/30 dark:text-rose-300">
                  {isAr ? 'لا، مسح كل الأسئلة' : 'No, clear all questions'}
                </button>
              </div>
            </div>
          </div>
        </OverlayPortal>
      )}

      {/* Fullscreen AI Generation Loading Screen with blob animation */}

        <OverlayPortal>
          {(isGenerating || isGeneratingAi || isGeneratingPaste || isProcessingOcr) && (
          <div



            className="fixed inset-0 z-50 overflow-y-auto overscroll-contain bg-[#F8FAFC] p-4 dark:bg-[#090d16] flex flex-col items-center justify-center font-sans"
            dir={isAr ? 'rtl' : 'ltr'}
          >
            {/* Pulsating colorful blobs backing */}
            <div className="absolute inset-0 pointer-events-none opacity-60">
              <div className="absolute top-1/4 left-1/4 w-[300px] sm:w-[450px] h-[300px] sm:h-[450px] bg-blue-400 dark:bg-blue-600/30 rounded-full mix-blend-multiply dark:mix-blend-screen filter blur-[80px] sm:blur-[120px] motion-safe:animate-blob"></div>
              <div className="absolute top-1/3 right-1/4 w-[350px] sm:w-[500px] h-[350px] sm:h-[500px] bg-[#2AC3BB]/20 dark:bg-[#007472]/30 rounded-full mix-blend-multiply dark:mix-blend-screen filter blur-[80px] sm:blur-[120px] motion-safe:animate-blob animation-delay-2000"></div>
              <div className="absolute bottom-1/4 left-1/3 w-[280px] sm:w-[400px] h-[280px] sm:h-[400px] bg-pink-300 dark:bg-pink-600/30 rounded-full mix-blend-multiply dark:mix-blend-screen filter blur-[80px] sm:blur-[120px] motion-safe:animate-blob animation-delay-4000"></div>
            </div>

            <div className="relative z-10 my-auto w-full max-w-lg space-y-8 px-2 text-center sm:px-6">
              {/* Video loader engine — perfectly cropped inside circle with hidden edges */}
              <div className="flex justify-center">
                <div className="relative flex h-28 w-28 items-center justify-center rounded-full bg-gradient-to-br from-[#007472] to-[#2AC3BB] text-white shadow-[0_0_40px_rgba(0,116,114,0.4)] ring-2 ring-[#2AC3BB]/50">
                  <FileText className="h-10 w-10" aria-hidden="true" />
                </div>
                <div className="relative -ms-28 h-28 w-28 overflow-hidden rounded-full shadow-[0_0_40px_rgba(0,116,114,0.4)] ring-2 ring-[#2AC3BB]/50 transform-gpu motion-reduce:hidden">
                  <video
                    autoPlay
                    muted
                    playsInline
                    loop
                    preload="auto"
                    className="absolute inset-0 w-full h-full object-cover rounded-full"
                    src={`${import.meta.env.BASE_URL}videos/splash-intro.mp4`}
                  />
                  <div className="absolute inset-0 bg-[#007472]/20 pointer-events-none rounded-full" />
                </div>
              </div>

              {/* Title & Description */}
              <div className="space-y-3">
                {isProcessingOcr && (uploadedFile?.name || extractedAttachmentRef.current?.name) && (
                  <p className="mx-auto max-w-md truncate rounded-full border border-[#007472]/25 bg-white/60 px-4 py-1.5 text-xs font-black text-[#007472] dark:bg-slate-900/60 dark:text-[#2AC3BB]" title={uploadedFile?.name || extractedAttachmentRef.current?.name}>
                    {uploadedFile?.name || extractedAttachmentRef.current?.name}
                  </p>
                )}
                <h1 className="text-2xl sm:text-4.5xl font-black text-slate-800 dark:text-slate-100 tracking-wide motion-safe:animate-pulse font-display leading-tight">
                  {isProcessingOcr
                    ? fileProgressTitle(fileRunModeRef.current ?? extractionMode, isAr)
                    : (isAr ? 'جاري صياغة الأسئلة...' : 'Crafting questions...')}
                </h1>
                <p className="text-xs sm:text-sm text-slate-500 dark:text-slate-400 font-medium leading-relaxed max-w-md mx-auto">
                  {safeExtractionProgressMessage(overlayProgress?.message, isAr)}
                </p>
                {isProcessingOcr && (fileRunModeRef.current ?? extractionMode) === 'generate' && (() => {
                  const sizeMb = uploadedFile ? uploadedFile.size / (1024 * 1024) : 0;
                  const low = Math.max(1, Math.round(1 + targetCount / 12 + sizeMb));
                  const high = low + 2;
                  return <p className="text-xs sm:text-sm text-slate-500 dark:text-slate-400 font-bold leading-relaxed max-w-md mx-auto">{isAr ? `كل ما الملف كان أكبر، أخد وقت أطول — فمتقلقش. الوقت التقريبي من ${low} لـ${high} دقائق.` : `Larger files take longer — don't worry. Estimated time: ${low}–${high} minutes.`}</p>;
                })()}
                {isProcessingOcr && ocrProgress && (
                  <ol className="mx-auto flex max-w-md items-center justify-center gap-1.5" aria-label={isAr ? 'مراحل معالجة الملف' : 'File processing stages'}>
                    {([
                      { id: 'analyzing', ar: 'فحص الملف', en: 'Inspect' },
                      { id: (fileRunModeRef.current ?? extractionMode) === 'generate' ? 'generating' : 'extracting', ar: (fileRunModeRef.current ?? extractionMode) === 'generate' ? 'توليد الأسئلة' : 'استخراج الأسئلة', en: (fileRunModeRef.current ?? extractionMode) === 'generate' ? 'Generate' : 'Extract' },
                      { id: 'solving', ar: 'مراجعة الإجابات', en: 'Review answers' },
                      { id: 'compiling', ar: 'تجهيز الاختبار', en: 'Prepare quiz' },
                    ] as const).map((stage, stageIndex, stages) => {
                      const order = ['analyzing', 'extracting', 'generating', 'solving', 'compiling', 'saving'];
                      // Structuring extracted rows reports as 'generating' and
                      // saving as its own stage; fold both onto the shown steps.
                      const foldedStage = ocrProgress.stage === 'saving'
                        ? 'compiling'
                        : ocrProgress.stage === 'generating' && (fileRunModeRef.current ?? extractionMode) === 'literal'
                          ? 'extracting'
                          : ocrProgress.stage;
                      const currentAt = order.indexOf(foldedStage);
                      const stageAt = order.indexOf(stage.id);
                      const state = stageAt < currentAt ? 'done' : stageAt === currentAt ? 'current' : 'upcoming';
                      return (
                        <li key={stage.id} className="flex items-center gap-1.5" aria-current={state === 'current' ? 'step' : undefined}>
                          <span className={`flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-[10px] font-black transition-colors duration-300 motion-reduce:transition-none ${state === 'done' ? 'border-emerald-500/40 bg-emerald-500/10 text-emerald-700 dark:text-emerald-300' : state === 'current' ? 'border-[#007472]/40 bg-[#007472]/10 text-[#007472] dark:text-[#2AC3BB]' : 'border-slate-200 bg-white/50 text-slate-400 dark:border-slate-700 dark:bg-slate-900/50'}`}>
                            <span className={`h-1.5 w-1.5 rounded-full ${state === 'done' ? 'bg-emerald-500' : state === 'current' ? 'bg-[#2AC3BB] motion-safe:animate-ping' : 'bg-slate-300 dark:bg-slate-600'}`} aria-hidden="true" />
                            {isAr ? stage.ar : stage.en}
                          </span>
                          {stageIndex < stages.length - 1 && <span className="h-px w-3 bg-slate-300 dark:bg-slate-600" aria-hidden="true" />}
                        </li>
                      );
                    })}
                  </ol>
                )}
              </div>

              {/* High-end Progress Bar and Counter */}
              <div className="bg-white/40 dark:bg-slate-900/40 p-5 rounded-[24px] border border-slate-200/50 dark:border-slate-800/50 backdrop-blur-md shadow-lg space-y-3" aria-live="polite">
                <div className="flex justify-between items-center text-xs font-extrabold text-slate-700 dark:text-slate-300" dir={isAr ? 'rtl' : 'ltr'}>
                  <span>{isAr ? 'نسبة التقدم الكلية:' : 'Overall Progress:'}</span>
                  <span className="font-mono text-[#007472] dark:text-[#2AC3BB]">
                    {overlayProgress?.total === 1 && overlayProgress.percentage != null
                      ? `${Math.round(overlayProgress.percentage)}%`
                      : `${overlayProgress ? overlayProgress.current : 0} / ${overlayProgress ? overlayProgress.total : overlayFallbackTotal} ${isAr ? 'سؤال' : 'questions'}`}
                  </span>
                </div>
                <div className="w-full bg-slate-200 dark:bg-slate-800 h-2 rounded-full overflow-hidden">
                  <div
                    className="bg-[#EE8361] h-full transition-[width] duration-500 ease-out motion-reduce:transition-none"
                    style={{
                      width: `${Math.min(100, Math.max(8, (overlayProgress ? (overlayProgress.current / (overlayProgress.total || 1)) * 100 : 0)))}%`
                    }}
                  />
                </div>
                {isProcessingOcr && ocrProgress && (
                  <ExtractionTerminalLog
                    currentStage={ocrProgress.stage}
                    language={isAr ? 'ar' : 'en'}
                    mode={fileRunModeRef.current ?? extractionMode}
                    message={safeExtractionProgressMessage(ocrProgress.message, isAr)}
                    current={ocrProgress.current}
                    total={ocrProgress.total}
                    percentage={ocrProgress.percentage}
                  />
                )}
 <div className="text-xs font-mono text-slate-400 dark:text-slate-500 uppercase">
                  {isAr ? 'التقدم محفوظ تلقائياً؛ يمكنك مغادرة الصفحة والعودة لاحقاً من مركز المعالجة' : 'Progress is saved automatically; you can leave and return later from the Processing Center'}
                </div>
              </div>
            </div>
          </div>
          )}
        </OverlayPortal>


      <div
        className={`max-w-4xl mx-auto pb-16 motion-safe:animate-fade-in text-right bg-transparent ${routeMethod && !quizToEdit ? 'flex flex-col gap-6' : 'space-y-8'}`}
        dir="rtl"
        style={{
          // Keep the creator inside the site palette: the glass tokens fall back to
          // indigo/violet when --theme-primary is unset.
          ['--theme-primary' as string]: '#007472',
          ['--theme-primary-hover' as string]: '#005E5C',
          ['--theme-primary-light' as string]: '#FCF6EE',
          ['--theme-primary-dark' as string]: '#004847',
        } as React.CSSProperties}
      >
      {/* No top scrim/glow: it rendered as a giant empty dark-green
          transparent block above the first card on mobile dark mode
          (owner screenshot 2026-12-28). Content starts near the top. */}
      {!routeMethod && (
      <div data-guide="create-head" className="flex flex-col gap-4 px-2 pt-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="space-y-1">
          <h2 className="font-display font-black text-2xl sm:text-3xl text-slate-900 dark:text-[#FCF6EE] tracking-tight">
            {quizToEdit ? 'تعديل وتحديث الاختبار الحالي' : 'استوديو صياغة الأسئلة والاختبارات'}
          </h2>
          <p className="text-xs text-slate-500 dark:text-slate-400">
            {quizToEdit ? 'قم بتنقيح بيانات الأسئلة وخيارات الحل بدقة تامة ثم احفظ التعديلات.' : 'اختر طريقتك المفضلة لبدء صياغة اختبار حديث ومشاركته فوراً مع شبكتك العلمية.'}
          </p>
        </div>

        {quizToEdit && onCancelEdit && (
          <button
            onClick={onCancelEdit}
            className="flex items-center gap-1.5 px-4 py-2 text-xs font-bold text-slate-600 dark:text-slate-400 border border-slate-200 dark:border-slate-700 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800 transition-all cursor-pointer"
          >
            <ChevronLeft className="w-4 h-4 rtl:rotate-180" />
            <span>إلغاء التعديل</span>
          </button>
        )}
      </div>
      )}

      {filePageOpen && !quizToEdit && (
        <div className="order-1 px-0 pt-2">
          <FileProcessPageHeader
            isAr={isAr}
            fileName={uploadedFile?.name || extractedAttachmentRef.current?.name || ''}
            mode={extractionMode}
            sourceKind={sourceKind === 'image' ? 'image' : 'file'}
            onBack={closeFilePage}
            onCancel={closeFilePage}
            isProcessing={isProcessingOcr}
            result={fileResult && fileResult.mode === extractionMode ? fileResult : null}
            onNewOperation={() => {
              setFileResult(null);
              setActiveMode('ocr');
              setWizardStep(2);
            }}
            aiNameLocked={aiNameLocked}
            onUnlockAiName={() => setAiNameLocked(false)}
          />
        </div>
      )}

      {/* /create is only the chooser: it lists the methods, each card is its
          own route/page. No source panel, tab or mode switch lives here. */}
      {!quizToEdit && !routeMethod && (
        <section
          dir={isAr ? 'rtl' : 'ltr'}
          data-testid="create-chooser"
          data-guide="create-chooser"
          aria-label={isAr ? 'طرق إنشاء الاختبار' : 'Quiz creation methods'}
          className="relative z-30 rounded-[28px] border border-[#007472]/20 bg-white/70 p-4 backdrop-blur-xl motion-safe:animate-fade-in dark:border-[#2AC3BB]/20 dark:bg-slate-900/50 sm:p-6"
        >
          <h3 className="text-base font-black text-slate-900 dark:text-slate-50 sm:text-lg">
            {isAr ? 'اختر طريقة الإنشاء' : 'Choose a creation method'}
          </h3>
          <p className="mt-1 text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">
            {isAr
              ? 'كل طريقة ليها صفحتها لوحدها: من ملف، من صورة، من نص، من موضوع، أو يدوي. اختر واحدة وكمّل فيها للآخر.'
              : 'Every method has its own page: from a file, an image, text, a topic, or by hand. Pick one and finish on its page.'}
          </p>
          <div className="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {CREATE_METHODS.map((method) => {
              const MethodIcon = method.slug === 'extract-file' || method.slug === 'generate-file'
                ? FileText
                : method.slug === 'extract-image' || method.slug === 'generate-image'
                  ? Camera
                  : method.slug === 'text'
                    ? Type
                    : method.slug === 'topic'
                      ? Bot
                      : method.slug === 'import'
                        ? ClipboardPaste
                        : Plus;
              return (
                <button
                  key={method.slug}
                  type="button"
                  data-create-method={method.slug}
                  onClick={() => navigateCreate(method.slug)}
                  className="flex min-h-11 flex-col items-start gap-2 rounded-2xl border border-slate-200/70 bg-white/80 p-4 text-start transition-[border-color,box-shadow,transform] duration-200 hover:border-[#007472]/50 hover:shadow-md motion-safe:active:scale-[0.99] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-slate-700/70 dark:bg-slate-900/60"
                >
                  <span className="flex h-9 w-9 items-center justify-center rounded-xl bg-gradient-to-br from-[#007472] to-[#2AC3BB] text-white">
                    <MethodIcon className="h-4 w-4" aria-hidden="true" />
                  </span>
                  <span className="text-sm font-black text-slate-800 dark:text-slate-100">{isAr ? method.titleAr : method.titleEn}</span>
                  <span className="text-[11px] font-semibold leading-5 text-slate-500 dark:text-slate-400">{isAr ? method.hintAr : method.hintEn}</span>
                </button>
              );
            })}
          </div>

          {(title.trim() || questions.some(question => String(question.text || '').trim())) && (
            <button
              type="button"
              onClick={() => navigateCreate('manual')}
              className="mt-4 inline-flex min-h-11 items-center rounded-xl border border-[#007472]/25 bg-[#007472]/5 px-4 text-xs font-black text-[#007472] transition hover:bg-[#007472]/10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-[#2AC3BB]/30 dark:bg-[#2AC3BB]/10 dark:text-[#2AC3BB]"
            >
              {isAr ? 'عندك مسودة شغالة — كمّل تحريرها من صفحة اليدوي' : 'You have a draft in progress — continue it on the manual page'}
            </button>
          )}

          {activeExtractionJobs.length > 0 && (
            <div className="mt-4 rounded-xl border border-[#007472]/25 bg-[#007472]/5 p-3 text-start dark:border-[#2AC3BB]/30 dark:bg-[#2AC3BB]/10">
              <p className="text-xs font-black text-[#007472] dark:text-[#2AC3BB]">
                {isAr ? 'فيه استخراج شغّال على السيرفر دلوقتي' : 'An extraction is running on the server'}
              </p>
              <ul className="mt-2 space-y-2">
                {activeExtractionJobs.map(job => (
                  <li key={job.id} className="flex flex-wrap items-center justify-between gap-2 text-xs text-slate-700 dark:text-slate-200">
                    <span className="truncate">
                      {(job.sourceFileName || (isAr ? 'ملف' : 'File'))} · {job.progressPercentage}%
                    </span>
                    <button
                      type="button"
                      onClick={() => {
                        // Remember THIS job, then resume it on the extraction
                        // page. It works for a job another device started too.
                        rememberPendingExtractionJob(job);
                        navigateCreate('extract-file', { resume: '1' });
                      }}
                      className="inline-flex min-h-9 items-center rounded-lg border border-[#007472]/25 bg-white px-3 text-[11px] font-black text-[#007472] transition hover:bg-[#007472]/10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-[#2AC3BB]/30 dark:bg-slate-900 dark:text-[#2AC3BB]"
                    >
                      {isAr ? 'تابع من هنا' : 'Continue here'}
                    </button>
                  </li>
                ))}
              </ul>
            </div>
          )}

          {hasResumableWork && !resumeRequested && (
            <button
              type="button"
              onClick={() => {
                const stored = loadExtractedQuizDraft(draftOwnerId);
                if (stored) {
                  setPendingExtractedDraft(stored);
                  setShowResumeExtractedDraft(false);
                  handleResumeExtractedDraft(stored);
                  return;
                }
                // No local draft: only a remembered job can bring work back,
                // and that resumes on the extraction page.
                navigateCreate('extract-file', { resume: '1' });
              }}
              className="mt-4 inline-flex min-h-11 items-center rounded-xl border border-[#007472]/25 bg-[#007472]/5 px-4 text-xs font-black text-[#007472] transition hover:bg-[#007472]/10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-[#2AC3BB]/30 dark:bg-[#2AC3BB]/10 dark:text-[#2AC3BB]"
            >
              {isAr ? 'عندك شغل من ملف سابق؟ كمّل من هنا' : 'Work from an earlier file? Continue it here'}
            </button>
          )}
        </section>
      )}

      {/* Head of a non-file method page: its name, what it does, and the
          organised way back to the chooser with the draft preserved. */}
      {!quizToEdit && routeMethod && !routeMethod.isFilePage && (
        <section
          data-testid={`create-method-page-${routeMethod.slug}`}
          aria-label={isAr ? routeMethod.titleAr : routeMethod.titleEn}
          dir={isAr ? 'rtl' : 'ltr'}
          className="order-1 mt-2 space-y-4 rounded-[28px] border border-[#007472]/25 bg-white/80 p-5 text-start shadow-sm backdrop-blur-xl motion-safe:animate-fade-in dark:border-[#2AC3BB]/25 dark:bg-slate-900/60 sm:p-7"
        >
          <div className="flex flex-wrap items-center justify-between gap-2">
            <button
              type="button"
              onClick={backToChooser}
              className="inline-flex min-h-11 min-w-24 items-center justify-center gap-1.5 rounded-xl border border-slate-200 px-4 text-xs font-black text-[#007472] transition-[background-color,transform] duration-200 hover:bg-[#007472]/5 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-slate-700 dark:text-[#2AC3BB]"
            >
              <ChevronRight className="h-4 w-4 rtl:rotate-0 ltr:rotate-180" aria-hidden="true" />
              <span>{isAr ? 'رجوع لطرق الإنشاء' : 'Back to creation methods'}</span>
            </button>
            <span className="text-[11px] font-semibold text-slate-500 dark:text-slate-400">
              {isAr ? 'الرجوع مش بيمسح المسودة' : 'Going back keeps your draft'}
            </span>
          </div>
          <div>
            <h2 className="text-lg font-black text-slate-900 dark:text-slate-50 sm:text-xl">
              {isAr ? routeMethod.titleAr : routeMethod.titleEn}
            </h2>
            <p className="mt-1 text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">
              {isAr ? routeMethod.hintAr : routeMethod.hintEn}
            </p>
          </div>
          {/* Every creation page carries the name field with the AI-name
              lock at its top — text, topic, manual and import included,
              not only the file pages. */}
          <div className="space-y-2" data-testid="create-ai-name">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <label className="text-xs font-bold text-slate-600 dark:text-slate-400">{isAr ? 'اسم الاختبار' : 'Quiz name'}</label>
              <button
                type="button"
                aria-pressed={aiNameLocked}
                onClick={() => setAiNameLocked(prev => !prev)}
                className={`inline-flex min-h-11 items-center gap-1.5 rounded-xl border px-3 text-[11px] font-black transition-[background-color,color,transform] duration-200 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 ${aiNameLocked ? 'border-[#007472] bg-[#007472] text-white dark:border-[#2AC3BB] dark:bg-[#007472]' : 'border-[#007472]/30 bg-[#007472]/5 text-[#007472] hover:bg-[#007472]/10 dark:border-[#2AC3BB]/40 dark:text-[#2AC3BB]'}`}
              >
                <Wand2 className="h-3.5 w-3.5" />
                <span>{aiNameLocked ? (isAr ? 'الاسم هيتولد بالذكاء الاصطناعي — اضغط للإلغاء' : 'AI will name it — tap to cancel') : (isAr ? 'ولّد الاسم بالذكاء الاصطناعي' : 'Generate the name with AI')}</span>
              </button>
            </div>
            <input
              type="text"
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              disabled={aiNameLocked}
              dir="auto"
              placeholder={aiNameLocked ? (isAr ? 'الاسم هيتولد من المحتوى بعد ما الأسئلة تجهز' : 'The name will be generated from the content once questions are ready') : (isAr ? 'مثال: مراجعة الفصل الثالث' : 'e.g. Chapter 3 review')}
              className="w-full rounded-[18px] border border-slate-200/80 bg-slate-50/80 px-4 py-3 text-sm font-bold text-slate-800 outline-none transition-[border-color,opacity] duration-200 focus:border-[#007472] disabled:cursor-not-allowed disabled:opacity-60 dark:border-slate-800/80 dark:bg-slate-900/50 dark:text-slate-100"
            />
          </div>
        </section>
      )}

      {/* Import is its own page too, not a floating button over the chooser. */}
      {!quizToEdit && routeMethodSlug === 'import' && wizardStep === 2 && (
        <div className="order-3">
          <ScannedFileFallback
            isAr={isAr}
            variant="page"
            onImport={(imported) => {
              setQuestions(imported);
              goToEditor();
              navigateCreate('manual');
              // Locked/empty name is generated from the imported questions;
              // a typed name is never overwritten.
              fillGenericTitleAfterRun(title, imported);
              showToast(
                'success',
                isAr
                  ? `أُضيفت ${imported.length} سؤالًا إلى المحرر. راجع كل سؤال قبل النشر.`
                  : `Added ${imported.length} questions to the editor. Review each one before publishing.`,
              );
            }}
          />
        </div>
      )}

      {/* UI Panels for different creation modes */}
        {/* Panel 1: AI Prompt / Generating عن أي موضوع */}
        {wizardStep >= 2 && activeMode === 'ai' && !quizToEdit && (
          <div




            className="glass-card order-3 p-6 sm:p-10 rounded-[32px] space-y-6 relative overflow-hidden"
          >
            <div className="absolute -top-32 -left-32 w-64 h-64 bg-[#007472]/10 dark:bg-[#2AC3BB]/10 rounded-full blur-[60px] pointer-events-none" />
            <div className="absolute -bottom-32 -right-32 w-64 h-64 bg-[#2AC3BB]/10 rounded-full blur-[60px] pointer-events-none" />

            {showPaywallSentence && renderPaywallOverlay("كويز من جملة", "Single Sentence Quiz")}

            <div className="flex items-start gap-4 relative z-10" dir="rtl">
              <div className="p-3 bg-[#007472]/5 dark:bg-slate-800/80 rounded-2xl text-[#007472] dark:text-[#2AC3BB] shadow-sm border border-[#007472]/15 dark:border-[#2AC3BB]/15 dark:border-[#2AC3BB]/20">
                <MainLogo size="sm" showText={false} className="!h-6 !w-6" />
              </div>
              <div className="space-y-1 flex-1 text-right">
                <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
                  <h3 className="font-display font-black text-xl text-slate-800 dark:text-slate-100 tracking-tight">توليد اختبار فوري بالذكاء الاصطناعي التوليدي</h3>
                  {renderUsesIndicator(sentenceUses)}
                </div>
                <p className="text-xs text-slate-600 dark:text-slate-400 font-medium">
                  اكتب أي موضوع ترغب في إنشاء أسئلة حوله وسيقوم محرك الذكاء الاصطناعي بصياغتها وحفظها في المسودة لتراجعها وتعدلها قبل النشر النهائي.
                </p>
              </div>
            </div>

            <div className="space-y-4 pt-2 relative z-10">
              <div className="space-y-1.5">
                <label className="text-xs font-bold text-slate-600 dark:text-slate-300 tracking-wide uppercase px-1">الموضوع التعليمي المستهدف:</label>
                <input
                  type="text"
                  placeholder="مثال: لغات البرمجة الحديثة، أساسيات الكيمياء، الحرب العالمية الثانية..."
                  value={aiTopic}
                  onChange={(e) => setAiTopic(e.target.value)}
                  className="w-full bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 px-5 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-primary focus:ring-4 focus:ring-primary/10 transition-all font-medium text-right shadow-inner backdrop-blur-sm"
                  dir="rtl"
                />
              </div>

              <div className="space-y-2 text-right">
                <label className="text-xs font-semibold text-slate-500 dark:text-slate-400 block pb-2">{isAr ? 'عدد الأسئلة المطلوبة:' : 'Number of questions:'}</label>
                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3 max-h-[280px] overflow-y-auto pr-1" dir="rtl">
                  {COUNT_OPTIONS_NO_AUTO.map((opt) => {
                    const isSelected = aiCount === opt.value;
                    return (
                      <button

                        type="button"
                        onClick={() => setAiCount(opt.value)}
                        className={`group relative flex items-center justify-between p-3.5 rounded-2xl border transition-all duration-300 overflow-hidden text-right select-none active:scale-[0.98] cursor-pointer ${
                          isSelected
                            ? 'border-[#007472] dark:border-[#2AC3BB] bg-gradient-to-r from-[#007472]/10 to-[#2AC3BB]/5 shadow-[0_4px_20px_rgba(0,116,114,0.12)] ring-1 ring-[#007472]/20 dark:ring-[#2AC3BB]/20'
                            : 'border-slate-200 dark:border-slate-800 bg-slate-50/50 dark:bg-slate-900/30 hover:border-slate-300 dark:hover:border-slate-700 hover:bg-slate-100/50 dark:hover:bg-slate-900/50'
                        }`} key={opt.value}
                      >
                        {isSelected && (
                          <div className="absolute inset-0 bg-gradient-to-r from-[#007472]/5 to-[#2AC3BB]/5 opacity-100" />
                        )}
                        <div className="flex items-center gap-3 w-full flex-row-reverse text-right z-10">
                          <div className={`p-2.5 rounded-xl transition-all duration-300 ${
                            isSelected ? 'bg-[#007472]/50 text-white shadow-md shadow-[#007472]/20' : 'bg-slate-100 dark:bg-slate-800 text-slate-500 group-hover:bg-slate-200 dark:group-hover:bg-slate-700'
                          }`}>
                            <Icons8Icon name={opt.icon as any} size={28} />
                          </div>

                          <div className="flex-1 min-w-0 pr-1">
                            <div className={`text-xs font-extrabold tracking-tight ${isSelected ? 'text-[#007472] dark:text-[#2AC3BB]' : 'text-slate-700 dark:text-slate-300'}`}>
                              {isAr ? opt.label : opt.labelEn}
                            </div>
                            <div className="text-xs text-slate-600 dark:text-slate-400 font-medium truncate mt-0.5">
                              {isAr ? opt.sub : opt.subEn}
                            </div>
                          </div>

                          <div className={`w-5 h-5 rounded-full border flex items-center justify-center transition-all duration-300 mr-auto ${
                            isSelected ? 'border-[#007472] dark:border-[#2AC3BB] bg-[#007472]/50 text-white scale-100' : 'border-slate-300 dark:border-slate-700 bg-transparent scale-90'
                          }`}>
                            {isSelected ? (
                              <Check className="w-3 h-3 stroke-[3]" />
                            ) : (
                              <div className="w-1.5 h-1.5 rounded-full bg-slate-300 dark:bg-slate-700 group-hover:bg-slate-400" />
                            )}
                          </div>
                        </div>
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Question Type Selector UI */}
              <div className="space-y-2 text-right pt-1" dir="rtl">
                <label className="text-xs font-semibold text-slate-500 dark:text-slate-400 block pb-1">
                  {isAr ? 'اختر نوعاً أو أكثر من الأسئلة:' : 'Choose one or more question types:'}
                </label>
                <p className="mb-2 text-xs text-slate-400">{isAr ? 'يمكنك تحديد نوعين معاً. اضغط على البطاقة لتفعيلها أو إلغاء تفعيلها.' : 'Select two types together if needed. Tap a card to toggle it.'}</p>
                <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
                  {[
                    { id: 'mcq', label: isAr ? 'اختيار من متعدد' : 'Multiple Choice', icon: 'target', desc: isAr ? 'خيارات متعددة 4 إجابات' : '4-Option MCQs' },
                    { id: 'tf', label: isAr ? 'صح وخطأ فقط' : 'True / False', icon: 'bolt', desc: isAr ? 'عبارات صح أو خطأ' : 'True or False' },
                    { id: 'essay', label: isAr ? 'مقالي فقط' : 'Essay Questions', icon: 'pencil', desc: isAr ? 'أسئلة مع إجابات نموذجية' : 'Written Essays' },
                  ].map((typeOpt) => {
                    const typeId = typeOpt.id as PreferredQuestionType;
                    const isSelected = preferredQuestionTypes.includes(typeId);
                    return (
                      <button
                        key={typeOpt.id}
                        type="button"
                        onClick={() => setPreferredQuestionTypes(prev => prev.includes(typeId) ? (prev.length > 1 ? prev.filter(type => type !== typeId) : prev) : [...prev, typeId])}
                        className={`flex flex-col items-center justify-center p-3 rounded-2xl border text-center transition-all duration-200 cursor-pointer ${
                          isSelected
                            ? 'border-[#007472] dark:border-[#2AC3BB] bg-[#007472]/10 dark:bg-[#2AC3BB]/10 text-[#007472] dark:text-[#2AC3BB] ring-2 ring-[#007472]/20 dark:ring-[#2AC3BB]/20 font-black shadow-xs'
                            : 'border-slate-200 dark:border-slate-800 bg-slate-50/50 dark:bg-slate-900/30 text-slate-600 dark:text-slate-400 hover:border-slate-300 dark:hover:border-slate-700'
                        }`}
                      >
                        <Icons8Icon name={typeOpt.icon as any} size={28} className="mb-1" />
                        <span className="text-xs font-extrabold">{typeOpt.label}</span>
                        <span className="text-xs text-slate-600 dark:text-slate-400 font-medium mt-0.5 line-clamp-1">{typeOpt.desc}</span>
                      </button>
                    );
                  })}
                </div>
              </div>
            </div>

            {renderErrorMsg(aiError)}

            <button
              type="button"
              onClick={() => {
                if (userPlan !== 'Gold' && userPlan !== 'Diamond' && sentenceUses <= 0) {
                  setShowPaywallSentence(true);
                  return;
                }
                handleGenerateAiQuiz();
              }}
               disabled={isGeneratingAi || isGenerating || (!aiNameLocked && !title.trim())}
              className={`w-full flex items-center justify-center gap-2 px-6 py-3.5 rounded-2xl text-white font-bold transition-all disabled:opacity-50 cursor-pointer ${
                (userPlan !== 'Gold' && userPlan !== 'Diamond' && sentenceUses <= 0)
                  ? 'bg-slate-400 dark:bg-slate-700 hover:bg-slate-500'
                  : 'bg-primary hover:bg-primary-hover'
              }`}
            >
              {isGeneratingAi ? (
                <div className="flex flex-col items-center justify-center w-full relative">
                  <div className="flex justify-between w-full text-xs font-bold mb-1.5 px-1" dir="rtl">
                    <div className="flex items-center gap-1.5">
                      <div className="w-3.5 h-3.5 border-2 border-white border-t-transparent rounded-full animate-spin" />
                      <span>{generationProgress?.message || 'جاري الصياغة والتحليل بالذكاء الاصطناعي...'}</span>
                    </div>
                    <span><span dir="ltr">{generationProgress ? generationProgress.current : 0} / {generationProgress ? generationProgress.total : aiCount}</span> سؤال</span>
                  </div>
                  <div className="w-full bg-white/20 h-1.5 rounded-full overflow-hidden">
                    <div
                      className="bg-white h-full transition-all duration-300 ease-out"
                      style={{ width: `${Math.min(100, Math.max(5, (generationProgress ? (generationProgress.current / (generationProgress.total || 1)) * 100 : 0)))}%` }}
                    />
                  </div>
                </div>
              ) : (
                <>
                  <Wand2 className="w-4 h-4" />
                  <span>توليد الاختبار الآن</span>
                </>
              )}
            </button>
            {!aiNameLocked && !title.trim() && (
              <p className="text-[11px] font-black text-amber-600 dark:text-amber-400" role="note">
                {isAr ? 'اكتب اسم الاختبار فوق، أو فعّل «ولّد الاسم بالذكاء الاصطناعي»، عشان تقدر تبدأ.' : 'Write the quiz name above, or turn on AI naming, to start.'}
              </p>
            )}
          </div>
        )}

        {/* Panel 2: Pasted Text / PDF Text Paste */}
        {wizardStep >= 2 && activeMode === 'paste' && !quizToEdit && (
          <div




            className="glass-card order-3 p-6 sm:p-10 rounded-[32px] space-y-6 relative overflow-hidden"
          >
            <div className="absolute top-0 right-0 w-64 h-64 bg-amber-500/10 rounded-full blur-[60px] pointer-events-none" />

            {showPaywallBook && renderPaywallOverlay("استخراج من نص كتاب", "Book Text Extractions")}

            <div className="flex items-start gap-4 relative z-10" dir="rtl">
              <div className="p-3 bg-amber-50 dark:bg-slate-800/80 rounded-2xl text-amber-600 dark:text-amber-400 shadow-sm border border-amber-100 dark:border-amber-900/30">
                <FileText className="w-6 h-6" />
              </div>
              <div className="space-y-1 flex-1 text-right">
                <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
                  <h3 className="font-display font-black text-xl text-slate-800 dark:text-slate-100 tracking-tight">تحويل النصوص المنسوخة (كتب ومستندات)</h3>
                  {renderUsesIndicator(bookUses)}
                </div>
                <p className="text-xs text-slate-600 dark:text-slate-400 font-medium">
                  انسخ المادة العلمية أو الصفحات التي قمت بنسخها من ملفات الـ PDF أو المحاضرات والكتب، ثم الصقها هنا مباشرة. سيقوم الذكاء الاصطناعي بصياغة أسئلة اختبار دقيقة فوراً وبنفس لغة الفقرات المرفقة تماماً.
                </p>
              </div>
            </div>

            <div className="space-y-1.5 pt-2 relative z-10">
              <label className="text-xs font-bold text-slate-600 dark:text-slate-300 tracking-wide uppercase px-1">الصق محتوى الفقرات أو نصوص ملف الـ PDF هنا:</label>
              <textarea
                rows={8}
                placeholder="مثال:
Chapter 1: Fundamentals of Computing
A computer is a digital electronic machine...
أو الصق باللغة العربية، وسيتم الحفاظ على لغة الأسئلة دون ترجمة إجبارية..."
                value={pastedText}
                onChange={(e) => setPastedText(e.target.value)}
                className="w-full bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 px-5 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-primary focus:ring-4 focus:ring-primary/10 transition-all font-medium text-right shadow-inner resize-none backdrop-blur-sm"
              />
            </div>

            <div className="space-y-4 pt-2">
              <div className="space-y-2 text-right">
                <label className="text-xs font-semibold text-slate-500 dark:text-slate-400 block pb-2">{isAr ? 'عدد الأسئلة المطلوبة:' : 'Number of questions:'}</label>
                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-3 max-h-[280px] overflow-y-auto pr-1" dir="rtl">
                  {COUNT_OPTIONS_WITH_AUTO.map((opt) => {
                    const isSelected = pasteCount === opt.value;
                    return (
                      <button

                        type="button"
                        onClick={() => setPasteCount(opt.value)}
                        className={`group relative flex items-center justify-between p-3.5 rounded-2xl border transition-all duration-300 overflow-hidden text-right select-none active:scale-[0.98] cursor-pointer ${
                          isSelected
                            ? 'border-[#007472] dark:border-[#2AC3BB] bg-gradient-to-r from-[#007472]/10 to-[#2AC3BB]/5 shadow-[0_4px_20px_rgba(0,116,114,0.12)] ring-1 ring-[#007472]/20 dark:ring-[#2AC3BB]/20'
                            : 'border-slate-200 dark:border-slate-800 bg-slate-50/50 dark:bg-slate-900/30 hover:border-slate-300 dark:hover:border-slate-700 hover:bg-slate-100/50 dark:hover:bg-slate-900/50'
                        }`} key={opt.value}
                      >
                        {isSelected && (
                          <div className="absolute inset-0 bg-gradient-to-r from-[#007472]/5 to-[#2AC3BB]/5 opacity-100" />
                        )}
                        <div className="flex items-center gap-3 w-full flex-row-reverse text-right z-10">
                          <div className={`p-2.5 rounded-xl transition-all duration-300 ${
                            isSelected ? 'bg-[#007472]/50 text-white shadow-md shadow-[#007472]/20' : 'bg-slate-100 dark:bg-slate-800 text-slate-500 group-hover:bg-slate-200 dark:group-hover:bg-slate-700'
                          }`}>
                            <Icons8Icon name={opt.icon as any} size={28} />
                          </div>

                          <div className="flex-1 min-w-0 pr-1">
                            <div className={`text-xs font-extrabold tracking-tight ${isSelected ? 'text-[#007472] dark:text-[#2AC3BB]' : 'text-slate-700 dark:text-slate-300'}`}>
                              {isAr ? opt.label : opt.labelEn}
                            </div>
                            <div className="text-xs text-slate-600 dark:text-slate-400 font-medium truncate mt-0.5">
                              {isAr ? opt.sub : opt.subEn}
                            </div>
                          </div>

                          <div className={`w-5 h-5 rounded-full border flex items-center justify-center transition-all duration-300 mr-auto ${
                            isSelected ? 'border-[#007472] dark:border-[#2AC3BB] bg-[#007472]/50 text-white scale-100' : 'border-slate-300 dark:border-slate-700 bg-transparent scale-90'
                          }`}>
                            {isSelected ? (
                              <Check className="w-3 h-3 stroke-[3]" />
                            ) : (
                              <div className="w-1.5 h-1.5 rounded-full bg-slate-300 dark:bg-slate-700 group-hover:bg-slate-400" />
                            )}
                          </div>
                        </div>
                      </button>
                    );
                  })}
                </div>
              </div>

              <div className="pt-2">
                <button
                  type="button"
                  onClick={() => {
                    if (userPlan !== 'Gold' && userPlan !== 'Diamond' && bookUses <= 0) {
                      setShowPaywallBook(true);
                      return;
                    }
                    handleGenerateFromPastedText();
                  }}
                  disabled={isGeneratingPaste || isGenerating || (!aiNameLocked && !title.trim()) || (!pastedText.trim() && (userPlan === 'Gold' || userPlan === 'Diamond' || bookUses > 0))}
                  className={`w-full flex items-center justify-center gap-2 px-6 py-3.5 rounded-2xl text-white font-bold transition-all disabled:opacity-50 cursor-pointer ${
                    (userPlan !== 'Gold' && userPlan !== 'Diamond' && bookUses <= 0)
                      ? 'bg-slate-400 dark:bg-slate-700 hover:bg-slate-500'
                      : 'bg-primary hover:bg-primary-hover'
                  }`}
                >
                  {isGeneratingPaste ? (
                    <div className="flex flex-col items-center justify-center w-full relative">
                      <div className="flex justify-between w-full text-xs font-bold mb-1.5 px-1" dir="rtl">
                        <div className="flex items-center gap-1.5">
                          <div className="w-3.5 h-3.5 border-2 border-white border-t-transparent rounded-full animate-spin" />
                          <span>{generationProgress?.message || 'جاري القراءة وصياغة الأسئلة...'}</span>
                        </div>
                        <span><span dir="ltr">{generationProgress ? generationProgress.current : 0} / {generationProgress ? generationProgress.total : pasteCount}</span> سؤال</span>
                      </div>
                      <div className="w-full bg-white/20 h-1.5 rounded-full overflow-hidden">
                        <div
                          className="bg-white h-full transition-all duration-300 ease-out"
                          style={{ width: `${Math.min(100, Math.max(5, (generationProgress ? (generationProgress.current / (generationProgress.total || 1)) * 100 : 0)))}%` }}
                        />
                      </div>
                    </div>
                  ) : (
                    <>
                      <Wand2 className="w-4 h-4" />
                      <span>تحويل النصوص إلى اختبار جاهز</span>
                    </>
                  )}
                </button>
                {!aiNameLocked && !title.trim() && (
                  <p className="mt-2 text-[11px] font-black text-amber-600 dark:text-amber-400" role="note">
                    {isAr ? 'اكتب اسم الاختبار فوق، أو فعّل «ولّد الاسم بالذكاء الاصطناعي»، عشان تقدر تبدأ.' : 'Write the quiz name above, or turn on AI naming, to start.'}
                  </p>
                )}
              </div>
            </div>

            {renderErrorMsg(pasteError)}
          </div>
        )}

        {/* Panel 2: Image OCR & PDF Upload */}
        {wizardStep >= 2 && activeMode === 'ocr' && !quizToEdit && (
          <div




            className="glass-card order-3 p-6 sm:p-10 rounded-[32px] space-y-6 relative overflow-hidden"
          >
            <div className="absolute top-0 right-0 w-64 h-64 bg-amber-500/10 rounded-full blur-[60px] pointer-events-none" />

            {showPaywallOcr && renderPaywallOverlay(extractionMode === 'generate' ? (sourceKind === 'image' ? "التوليد من صورة" : "التوليد من ملف") : (sourceKind === 'image' ? "الاستخراج من صورة" : "الاستخراج من ملف"), extractionMode === 'generate' ? "Generation" : "Extraction")}

            <div className="flex items-start gap-4 relative z-10" dir="rtl">
              <div className="p-3 bg-amber-50 dark:bg-slate-800/80 rounded-2xl text-amber-600 dark:text-amber-400 shadow-sm border border-amber-100 dark:border-amber-900/30">
                <Camera className="w-6 h-6" />
              </div>
              <div className="space-y-1 flex-1 text-right">
                <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
                  <h3 className="font-display font-black text-xl text-slate-800 dark:text-slate-100 tracking-tight">{sourceKind === 'image' ? (isAr ? 'ارفع الصورة وظبّط الإعدادات' : 'Attach the image and set the options') : (isAr ? 'ارفع الملف وظبّط الإعدادات' : 'Attach the file and set the options')}</h3>
                  {renderUsesIndicator(fileUses)}
                </div>
                <p className="text-xs text-slate-600 dark:text-slate-400 font-medium">
                  {sourceKind === 'image'
                    ? (extractionMode === 'generate'
                      ? (isAr ? 'ارفع صورة فيها شرح أو مخطط، وهنولّد أسئلة جديدة من محتواها بالعدد والإعدادات اللي تختارها تحت.' : 'Attach an image with explanation material or a diagram, and new questions will be generated from it with the count and settings below.')
                      : (isAr ? 'ارفع صورة لورقة امتحان عليها أسئلة، وهنستخرج الأسئلة الموجودة فيها زي ما هي.' : 'Attach a photo of an exam paper, and the existing questions will be extracted as they are.'))
                    : (extractionMode === 'generate'
                      ? (isAr ? 'ارفع ملف PDF/Word فيه شرح، وهنولّد أسئلة جديدة من محتواه بالعدد والإعدادات اللي تختارها تحت.' : 'Attach a PDF/Word file with explanation material, and new questions will be generated from it with the count and settings below.')
                      : (isAr ? 'ارفع ملف PDF/Word فيه أسئلة، وهنستخرج الأسئلة الموجودة فيه زي ما هي.' : 'Attach a PDF/Word file that contains questions, and the existing questions will be extracted as they are.'))}
                </p>
              </div>
            </div>

            {uploadedFile && !filePageOpen && (
              <div className="relative z-10 rounded-2xl border border-[#007472]/20 bg-[#007472]/5 px-4 py-3 text-right dark:border-[#2AC3BB]/20 dark:bg-[#007472]/15" dir="rtl">
                <p className="text-xs font-black uppercase tracking-wide text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'مصدر الاختبار' : 'Quiz source'}</p>
                <p className="mt-1 truncate text-sm font-extrabold text-slate-800 dark:text-slate-100" title={uploadedFile.name}>{uploadedFile.name}</p>
                {!isGenericExtractionTitle(title) && (
                  <p className="mt-1 text-xs font-bold text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'الموضوع المستخلص:' : 'Extracted topic:'} {title}</p>
                )}
              </div>
            )}

            {/* Conditional Google Drive integration layout */}
            {gdriveAccount && sourceKind === 'file' && !uploadedFile ? (
              <div className="grid grid-cols-1 md:grid-cols-2 gap-6 relative z-10" dir="rtl">
                {/* Column 1: Choose from device (Drag & Drop) */}
                <div
                  onDragEnter={handleDrag}
                  onDragOver={handleDrag}
                  onDragLeave={handleDrag}
                  onDrop={handleDrop}
                  className={`relative border-2 border-dashed rounded-[24px] p-8 text-center transition-all duration-300 flex flex-col justify-center items-center min-h-[220px] ${
                    dragActive
                      ? 'border-primary bg-primary/5 scale-[1.02] shadow-lg shadow-primary/10'
                      : 'border-slate-300 dark:border-slate-700 bg-slate-50/50 dark:bg-slate-900/40 hover:bg-slate-100/50 hover:border-primary/50 cursor-pointer backdrop-blur-sm'
                  }`}
                >
                  <input
                    type="file"
                    id="document-upload-input"
                    accept={'application/pdf, .doc, .docx, .xls, .xlsx, .ppt, .pptx, application/msword, application/vnd.openxmlformats-officedocument.wordprocessingml.document, application/vnd.ms-excel, application/vnd.openxmlformats-officedocument.spreadsheetml.sheet, application/vnd.ms-powerpoint, application/vnd.openxmlformats-officedocument.presentationml.presentation'}
                    onChange={handleFileChange}
                    className="hidden"
                  />
                  <label htmlFor="document-upload-input" className="cursor-pointer space-y-3 block w-full">
                    <div className="w-12 h-12 bg-white dark:bg-slate-800 border border-slate-100 dark:border-slate-700 shadow-xs rounded-full flex items-center justify-center mx-auto text-slate-400">
                      <FileText className="w-5 h-5 text-primary" />
                    </div>
                    <div className="space-y-1">
                      <p className="text-sm font-semibold text-slate-700 dark:text-slate-300">{isAr ? 'اختر ملفاً من جهازك' : 'Choose file from device'}</p>
                      <p className="text-xs text-slate-600 dark:text-slate-400 font-medium font-sans">{isAr ? 'اسحب وأسقط ملف PDF/Word هنا' : 'Drag & drop a PDF/Word file here'}</p>
                    </div>
                  </label>
                </div>

                {/* Column 2: Import from Google Drive (Connected) */}
                <div
                  onClick={() => setIsDrivePickerOpen(true)}
                  className="group relative border border-slate-200 dark:border-slate-800 rounded-[24px] p-8 text-center bg-gradient-to-br from-[#1a73e8]/5 via-[#34a853]/5 to-[#f9ab00]/5 hover:from-[#1a73e8]/10 hover:via-[#34a853]/10 hover:to-[#f9ab00]/10 border-[#007472]/15 hover:border-[#2AC3BB]/30 cursor-pointer backdrop-blur-sm shadow-sm hover:shadow-lg hover:shadow-primary/5 transition-all duration-300 flex flex-col justify-center items-center min-h-[220px]"
                >
                  <div className="absolute inset-0 bg-radial-gradient from-[#007472]/5 to-transparent opacity-0 group-hover:opacity-100 transition-opacity duration-300 rounded-[24px]" />

                  <div className="w-14 h-14 rounded-2xl bg-white dark:bg-slate-900 shadow-md flex items-center justify-center shrink-0 relative z-10 group-hover:scale-110 transition-transform duration-300 border border-slate-100 dark:border-slate-800">
                    <svg className="w-8 h-8" viewBox="0 0 1000 866" xmlns="http://www.w3.org/2000/svg">
                      <path d="M333.333 0L500 288.675L166.667 866.025L0 577.35Z" fill="#0F9D58" />
                      <path d="M166.667 866.025L833.333 866.025L666.667 577.35L333.333 577.35Z" fill="#4285F4" />
                      <path d="M666.667 0L1000 577.35L833.333 866.025L500 288.675Z" fill="#FFBA00" />
                    </svg>
                  </div>

                  <div className="space-y-1 relative z-10">
                    <p className="text-sm font-black text-slate-800 dark:text-slate-100 leading-tight">
                      {isAr ? 'استيراد من Google Drive' : 'Import from Google Drive'}
                    </p>
                    <p className="text-xs text-slate-400 dark:text-[#2AC3BB] font-bold">
                      {extractionMode === 'generate' ? (isAr ? 'توليد من مستندات السحابة' : 'Generate from cloud documents') : (isAr ? 'استخراج من مستندات السحابة' : 'Extract from cloud documents')}
                    </p>
                  </div>
                </div>
              </div>
            ) : (
              /* Standard file upload zone if Google Drive is not connected OR a file is already uploaded */
              <div
                onDragEnter={handleDrag}
                onDragOver={handleDrag}
                onDragLeave={handleDrag}
                onDrop={handleDrop}
                className={`relative border-2 border-dashed rounded-[24px] p-8 sm:p-10 text-center transition-all duration-300 z-10 ${
                  dragActive
                    ? 'border-primary bg-primary/5 scale-[1.02] shadow-lg shadow-primary/10'
                    : 'border-slate-300 dark:border-slate-700 bg-slate-50/50 dark:bg-slate-900/40 hover:bg-slate-100/50 hover:border-primary/50 cursor-pointer backdrop-blur-sm'
                }`}
              >
                <input
                  type="file"
                  id="document-upload-input"
                  accept={sourceKind === 'image' ? 'image/*' : 'application/pdf, .doc, .docx, .xls, .xlsx, .ppt, .pptx, application/msword, application/vnd.openxmlformats-officedocument.wordprocessingml.document, application/vnd.ms-excel, application/vnd.openxmlformats-officedocument.spreadsheetml.sheet, application/vnd.ms-powerpoint, application/vnd.openxmlformats-officedocument.presentationml.presentation'}
                  onChange={handleFileChange}
                  className="hidden"
                />

                <label htmlFor="document-upload-input" className="cursor-pointer space-y-3 block">
                  {uploadedFile ? (
                    <div className="space-y-4">
                      {fileType === 'image' && uploadedFilePreview ? (
                        <QuestionMedia
                          src={uploadedFilePreview}
                          alt={isAr ? 'معاينة الملف المصدر' : 'Source file preview'}
                          eager
                          className="max-h-48 rounded-xl shadow-md"
                          containerClassName="mx-auto max-w-full"
                        />
                      ) : (
                        <div className="w-20 h-20 bg-red-50 dark:bg-red-950/20 border border-red-100 dark:border-red-800 shadow-xs rounded-3xl flex items-center justify-center mx-auto text-red-500">
                          <FileText className="w-10 h-10" />
                        </div>
                      )}
                      <div className="space-y-1">
                        <p className="text-sm font-bold text-slate-700 dark:text-slate-300">{uploadedFile.name}</p>
                        <p className="text-xs text-slate-400">{(uploadedFile.size / (1024 * 1024)).toFixed(2)} MB • {isAr ? 'اضغط مجدداً لاستبدال المستند' : 'Click again to replace document'}</p>
                      </div>
                    </div>
                  ) : (
                    <div className="py-6 space-y-3">
                      <div className="w-14 h-14 bg-white dark:bg-slate-800 border border-slate-100 dark:border-slate-700 shadow-xs rounded-full flex items-center justify-center mx-auto text-slate-400">
                        <FileText className="w-6 h-6 text-primary" />
                      </div>
                      <div className="space-y-1">
                        <p className="text-sm font-semibold text-slate-755 dark:text-slate-300">{sourceKind === 'image' ? (isAr ? 'اسحب الصورة وألقها هنا' : 'Drag & drop the image here') : (isAr ? 'اسحب ملف PDF/Word وألقه هنا' : 'Drag & drop a PDF/Word file here')}</p>
                        <p className="text-xs text-slate-400 font-medium font-sans">{sourceKind === 'image' ? (isAr ? 'يدعم JPG وPNG وGIF وAVIF' : 'Supports JPG, PNG, GIF, and AVIF') : (isAr ? 'يدعم PDF وWord وExcel وPowerPoint' : 'Supports PDF, Word, Excel, and PowerPoint files')}
</p>
                      </div>
                    </div>
                  )}
                </label>
              </div>
            )}

            {/* Subtle placeholder link if Google Drive is NOT connected and no file is uploaded */}
            {!gdriveAccount && sourceKind === 'file' && !uploadedFile && (
              <div className="flex justify-center pt-2 relative z-10" dir="rtl">
                <button
                  type="button"
                  onClick={() => {
                    const basePath = window.location.hostname.includes('github.io') ? '/quiz-space/' : '/';
                    window.history.pushState(null, '', `${basePath}dashboard/settings?section=connected`);
                  }}
                  className="text-xs text-[#007472] hover:text-[#007472] dark:text-[#2AC3BB] dark:hover:text-[#2AC3BB] font-bold hover:underline cursor-pointer flex items-center gap-1.5 bg-[#007472]/5 dark:bg-[#2AC3BB]/10 px-4 py-2.5 rounded-xl border border-[#007472]/15 dark:border-[#2AC3BB]/20 hover:border-[#007472]/30"
                >
                  <span>{extractionMode === 'generate' ? (isAr ? '+ ربط حساباتك السحابية للتوليد من ملفاتها' : '+ Connect your cloud accounts to generate from their files') : (isAr ? '+ ربط حساباتك السحابية للاستخراج من ملفاتها' : '+ Connect your cloud accounts to extract from their files')}</span>
                </button>
              </div>
            )}

            {renderErrorMsg(ocrError)}

            {uploadedFile && (fileType === 'pdf' || fileType === 'document') && (
              <div className="space-y-3 p-4 bg-slate-50/50 dark:bg-slate-900/30 border border-slate-200 dark:border-slate-800 rounded-2xl text-right motion-safe:animate-fade-in">
                <div className="flex items-start gap-3 rounded-2xl border border-[#007472]/20 dark:border-[#2AC3BB]/20 bg-[#007472]/5 p-4 dark:border-[#2AC3BB]/20 dark:bg-[#007472]/10 dark:bg-[#2AC3BB]/10" dir="rtl">
                  <Icons8Icon name="sparkles" size={28} />
                  <div>
                    <p className="text-xs font-black text-[#007472] dark:text-[#2AC3BB]">{extractionMode === 'generate' ? (isAr ? 'توليد شامل من محتوى الملف' : 'Comprehensive generation from the file') : (isAr ? 'استخراج شامل بدون حد لعدد الأسئلة' : 'Comprehensive extraction, no question limit')}</p>
                    <p className="mt-1 text-xs leading-5 text-slate-600 dark:text-slate-400">{extractionMode === 'generate' ? (isAr ? 'سيقرأ النظام شرح الملف بالكامل ويولّد أسئلة جديدة منه بالعدد اللي تختاره تحت، مع إزالة التكرار فقط.' : 'The whole file explanation is read and new questions are generated from it, in the count you pick below, with duplicates removed.') : (isAr ? 'سيقرأ النظام الملف بالكامل ويستخرج كل أسئلة MCQ وTrue/False المسموح بها حسب اختيارك، مع إزالة التكرار فقط.' : 'The whole file is read and every allowed MCQ and True/False question is extracted, per your selection, with duplicates removed.')}</p>
                  </div>
                </div>
              </div>
            )}

            {/* Question Type Selector UI for Document Upload */}
            {uploadedFile && (
              <div className="space-y-2 text-right p-4 bg-slate-50/50 dark:bg-slate-900/30 border border-slate-200 dark:border-slate-800 rounded-2xl motion-safe:animate-fade-in" dir="rtl">
                  <label className="text-xs font-semibold text-slate-500 dark:text-slate-400 block pb-1">
                    {extractionMode === 'generate'
                      ? (isAr ? 'اختر نوعاً أو أكثر للأسئلة اللي هتتولّد:' : 'Choose one or more types for the generated questions:')
                      : (isAr ? 'اختر نوعاً أو أكثر من أسئلة الملف:' : 'Choose one or more question types from the file:')}
                  </label>
                  <p className="mb-2 text-xs text-slate-400">{extractionMode === 'generate' ? (isAr ? 'يمكنك تحديد نوعين معاً. سيحافظ التوليد على لغة الملف ويستخدم الأنواع المحددة فقط.' : 'Select two types together. Generation keeps the file language and uses only selected types.') : (isAr ? 'يمكنك تحديد نوعين معاً. الاستخراج بياخد من الملف الأنواع المحددة فقط، من غير ما يولّد غيرها.' : 'Select two types together. Extraction takes only the selected types from the file and generates nothing else.')}</p>
                  <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5">
                    {[
                      { id: 'mcq', label: isAr ? 'اختيار من متعدد' : 'Multiple Choice', icon: 'target', desc: isAr ? 'خيارات متعددة 4 إجابات' : '4-Option MCQs' },
                      { id: 'tf', label: isAr ? 'صح وخطأ فقط' : 'True / False', icon: 'bolt', desc: isAr ? 'عبارات صح أو خطأ' : 'True or False' },
                      { id: 'essay', label: isAr ? 'مقالي فقط' : 'Essay Questions', icon: 'pencil', desc: isAr ? 'أسئلة مع إجابات نموذجية' : 'Written Essays' },
                    ].map((typeOpt) => {
                      const typeId = typeOpt.id as PreferredQuestionType;
                      const isSelected = preferredQuestionTypes.includes(typeId);
                      return (
                        <button
                          key={typeOpt.id}
                          type="button"
                          onClick={() => setPreferredQuestionTypes(prev => prev.includes(typeId) ? (prev.length > 1 ? prev.filter(type => type !== typeId) : prev) : [...prev, typeId])}
                          className={`flex flex-col items-center justify-center p-3 rounded-2xl border text-center transition-all duration-200 cursor-pointer ${
                            isSelected
                              ? 'border-[#007472] dark:border-[#2AC3BB] bg-[#007472]/10 dark:bg-[#2AC3BB]/10 text-[#007472] dark:text-[#2AC3BB] ring-2 ring-[#007472]/20 dark:ring-[#2AC3BB]/20 font-black shadow-xs'
                              : 'border-slate-200 dark:border-slate-800 bg-white/60 dark:bg-slate-900/40 text-slate-600 dark:text-slate-400 hover:border-slate-300 dark:hover:border-slate-700'
                          }`}
                        >
                          <Icons8Icon name={typeOpt.icon as any} size={28} className="mb-1" />
                          <span className="text-xs font-extrabold">{typeOpt.label}</span>
                          <span className="text-xs text-slate-600 dark:text-slate-400 font-medium mt-0.5 line-clamp-1">{typeOpt.desc}</span>
                        </button>
                      );
                    })}
                  </div>
                </div>
              )}

            {/* Chat discussion file prompt box (As requested) */}
            {uploadedFile && (
              <div className="space-y-3.5 p-5 bg-gradient-to-br from-[#007472]/5 to-[#2AC3BB]/5 border border-[#007472]/15 dark:border-[#2AC3BB]/15 dark:border-slate-800/85 rounded-3xl text-right motion-safe:animate-fade-in shadow-xs">
                <div className="flex items-center gap-2 justify-end">
                  <span className="text-xs font-extrabold text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'دردشة توجيهية سريعة مع الملف (اختياري)' : 'Quick guidance chat with the file (optional)'}</span>
                  <div className="p-1 px-1.5 rounded-lg bg-[#007472]/10 dark:bg-[#007472]/20 text-[#007472] dark:text-[#2AC3BB]">
                    <MessageSquare className="w-3.5 h-3.5" />
                  </div>
                </div>

                <p className="text-xs text-slate-600 dark:text-slate-400 leading-normal">
                  {extractionMode === 'generate' ? (isAr ? 'أخبر الذكاء الاصطناعي بما تريد توليد أسئلة حوله أو التركيز عليه من هذا المصدر تحديداً (مثلاً: ركز على الفصل الثالث، واستبعد المقدمات، إلخ).' : 'Tell the AI what to generate questions about or focus on in this source (e.g. focus on chapter three, skip the introductions).') : (isAr ? 'أخبر الذكاء الاصطناعي عما تريد استخراجه أو التركيز عليه من هذا المصدر تحديداً (مثلاً: رتبها، استبعد مقدمات الفصول، ركز على أسئلة الامتحان فقط، إلخ).' : 'Tell the AI what to extract or focus on in this source (e.g. order them, skip chapter introductions, exam questions only).')}
                </p>

                <textarea
                  value={fileCustomPrompt}
                  onChange={(e) => setFileCustomPrompt(e.target.value)}
                  placeholder={fileGuidanceMessages.length > 0
                    ? (isAr ? 'اكتب سؤال متابعة عن الملف أو عدّل خطة الاستخراج...' : 'Ask a follow-up about the file or adjust the extraction plan...')
                    : (isAr ? "اكتب هنا أية شروط إضافية تود إجبار الذكاء الاصطناعي عليها لتفصيل محتوى الملف بدقة تامة..." : "Write here any extra constraints or chat prompts you would like the AI model to prioritize...")}
                  className="w-full h-24 p-3.5 bg-white/70 dark:bg-slate-900/60 border border-slate-200 dark:border-slate-800 rounded-2xl text-xs text-right text-slate-800 dark:text-slate-100 placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-[#007472]/25 focus:border-[#007472] dark:border-[#2AC3BB] transition-all font-sans"
                  dir="rtl"
                />

                {fileGuidanceMessages.length > 0 && (
                  <div className="max-h-64 space-y-2 overflow-y-auto rounded-2xl border border-[#007472]/20 dark:border-[#2AC3BB]/20 bg-slate-950/[0.03] p-3 dark:border-[#2AC3BB]/20 dark:bg-black/10" dir="rtl">
                    <div className="text-xs font-black text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'سجل الدردشة مع الملف' : 'File guidance chat'}</div>
                    {fileGuidanceMessages.map((message, index) => (
                      <div key={`${message.role}-${index}`} className={`rounded-xl px-3 py-2 text-xs leading-6 whitespace-pre-wrap ${message.role === 'user' ? 'bg-[#007472]/10 text-slate-800 dark:bg-[#007472]/20 dark:text-[#FCF6EE]' : 'bg-white/80 text-slate-700 dark:bg-slate-900/70 dark:text-slate-200'}`}>
                        <span className="mb-0.5 block text-xs font-black opacity-60">{message.role === 'user' ? (isAr ? 'أنت' : 'You') : 'Cosmo'}</span>
                        {message.text}
                      </div>
                    ))}
                    {fileGuidance && <div className="rounded-xl bg-white/80 px-3 py-2 text-xs leading-6 text-slate-700 dark:bg-slate-900/70 dark:text-slate-200 whitespace-pre-wrap">{fileGuidance}</div>}
                  </div>
                )}

                <div className="flex flex-col gap-2 rounded-2xl border border-[#007472]/20 dark:border-[#2AC3BB]/20 dark:border-[#2AC3BB]/20 bg-white/60 dark:bg-slate-950/30 p-3">
                  <div className="flex items-center justify-between gap-3" dir="rtl">
                    <span className="text-xs text-slate-500 dark:text-slate-400 leading-relaxed">
                      {extractionMode === 'generate' ? (isAr ? 'اجعل كوزمو يقرأ المصدر أولًا ويشرح لك ما سيفعله قبل التوليد.' : 'Let Cosmo read the source first and explain what it will do before generation.') : (isAr ? 'اجعل كوزمو يقرأ المصدر أولًا ويشرح لك ما سيفعله قبل الاستخراج.' : 'Let Cosmo read the source first and explain what it will do before extraction.')}
                    </span>
                    <button
                      type="button"
                      onClick={handleGuideFile}
                      disabled={isGuidingFile || isProcessingOcr || fileType === 'document' || uploadedFile.size > 10 * 1024 * 1024}
                      className="shrink-0 inline-flex items-center gap-1.5 rounded-xl bg-[#007472] px-3 py-2 text-xs font-black text-white shadow-sm shadow-[#007472]/20 transition hover:bg-[#005e5c] disabled:cursor-not-allowed disabled:opacity-50"
                    >
                      {isGuidingFile ? <span className="h-3 w-3 motion-safe:animate-spin rounded-full border-2 border-white/40 border-t-white" /> : <Star className="h-3.5 w-3.5" />}
                      {isGuidingFile ? (isAr ? 'جاري فهم الملف...' : 'Reading file...') : (isAr ? 'اسأل كوزمو عن الملف' : 'Ask Cosmo about file')}
                    </button>
                  </div>
                  {fileType === 'document' && (
                    <p className="text-xs text-amber-600 dark:text-amber-400" dir="rtl">
                      {isAr ? 'الدردشة التوجيهية متاحة للصور وPDF حاليًا، أما Word وExcel وPowerPoint فستستمر عبر استخراج الملف المباشر.' : 'Guided chat currently supports images and PDF; Word, Excel, and PowerPoint continue through direct extraction.'}
                    </p>
                  )}
                  {fileGuidanceError && (
                    <p className="text-xs font-bold text-rose-600 dark:text-rose-400" dir="rtl">{fileGuidanceError}</p>
                  )}
                  {fileGuidance && (
                    <div className="rounded-xl bg-[#007472]/5 dark:bg-[#007472]/20 dark:bg-[#007472]/10 p-3 text-xs leading-6 text-slate-700 dark:text-slate-200 whitespace-pre-wrap" dir="rtl">
                      {fileGuidance}
                    </div>
                  )}
                </div>

                {/* Quick assistant suggestion pills */}
                <div className="flex flex-wrap gap-1.5 justify-end pt-1">
                  {(isAr ? [
                    "استخرج كل الأسئلة بالكامل دون أي إسقاط أو كسل ",
                    "ركز فقط على أسئلة الفصول الأخيرة والامتحانات ",
                    "أريد أسئلة صعبة مع شرح تفصيلي ممتع للإجابة الصحيحة ",
                    "اجعل طابع الأسئلة اختيار من متعدد مع خيارات قريبة وممتازة "
                  ] : [
                    "Extract every question in full, dropping none ",
                    "Focus only on the last chapters and exam questions ",
                    "I want hard questions with a detailed explanation of the correct answer ",
                    "Make them multiple choice with close, strong options "
                  ]).map((sug, idx) => (
                    <button

                      type="button"
                      onClick={() => setFileCustomPrompt(sug)}
                      className="text-xs bg-white dark:bg-slate-800 text-slate-600 dark:text-slate-400 hover:text-[#007472] dark:hover:text-[#2AC3BB] border border-slate-200 dark:border-slate-700 hover:border-[#007472]/40 dark:hover:border-[#2AC3BB]/50 px-3 py-1.5 rounded-xl cursor-pointer transition-all active:scale-95" key={sug}
                    >
                      {sug}
                    </button>
                  ))}
                </div>
              </div>
            )}

            {/* Batch Progress Bar and Monitor (As requested) */}
            {isProcessingOcr && (
              <div className="p-5 rounded-2xl bg-amber-500/5 dark:bg-slate-900/30 border border-amber-500/15 dark:border-slate-800 space-y-5 shadow-xs">
                {uploadedFile && (
                  <div className="rounded-2xl border border-[#007472]/20 bg-[#007472]/5 px-4 py-3 text-right dark:border-[#2AC3BB]/20 dark:bg-[#007472]/15" dir="rtl">
                    <p className="text-xs font-black uppercase tracking-wide text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'مصدر الاختبار الجاري' : 'Current quiz source'}</p>
                    <p className="mt-1 truncate text-sm font-extrabold text-slate-800 dark:text-slate-100" title={uploadedFile.name}>{uploadedFile.name}</p>
                    {!isGenericExtractionTitle(title) && (
                      <p className="mt-1 text-xs font-bold text-[#007472] dark:text-[#2AC3BB]">{isAr ? 'الموضوع المستخلص:' : 'Extracted topic:'} {title}</p>
                    )}
                  </div>
                )}
                {ocrProgress && (
                  <>
                    <ExtractionTerminalLog
                      currentStage={ocrProgress.stage}
                      language={isAr ? 'ar' : 'en'}
                      mode={fileRunModeRef.current ?? extractionMode}
                    message={safeExtractionProgressMessage(ocrProgress.message, isAr)}
                      current={ocrProgress.current}
                      total={ocrProgress.total}
                      percentage={ocrProgress.percentage}
                    />
                    {postExtractionSolvePending && ocrProgress.stage === 'solving' && (
                      <div className="rounded-xl border border-[#007472]/20 dark:border-[#2AC3BB]/20 bg-[#007472]/5 dark:bg-[#007472]/20 px-3 py-2 text-right text-xs font-extrabold text-[#007472] dark:border-[#2AC3BB]/20 dark:bg-[#007472]/10 dark:text-[#2AC3BB]" dir="rtl">
                        {isAr ? 'هذه مرحلة مستقلة بعد الاستخراج: لا يتم حفظ أي إجابة قبل مطابقتها مع الاختيارات ومحتوى الملف.' : 'This is a separate stage after extraction: no answer is saved before it is checked against the options and the file.'}
                      </div>
                    )}
                  </>
                )}

                {ocrProgress && (
                  <>
                    <div className="flex justify-between items-center text-xs flex-row-reverse text-right">
                      <span className="font-extrabold text-amber-600 dark:text-amber-400">
                        {ocrProgress.stage === 'analyzing' && (isAr ? ' تجهيز وقراءة الملف...' : ' Preparing and reading the file...')}
                        {ocrProgress.stage === 'extracting' && (isAr ? ' قراءة النص والأسئلة من المصدر...' : ' Reading source text and questions...')}
                        {ocrProgress.stage === 'generating' && (isAr ? ' بناء أسئلة من كل نقطة في المصدر...' : ' Building questions from the source...')}
                        {ocrProgress.stage === 'solving' && (isAr ? ' مراجعة الإجابات مقابل المصدر...' : ' Reviewing answers against the source...')}
                        {ocrProgress.stage === 'saving' && (isAr ? ' حفظ الاختبار بعد التحقق...' : ' Saving the verified quiz...')}
                        {ocrProgress.stage === 'compiling' && (isAr ? ' تجميع الاختبار النهائي...' : ' Compiling the final quiz...')}
                      </span>
                      <span className="font-mono font-bold text-slate-500">
                        {ocrProgress.total > 0 ? (
                          <>
                            {Math.round(ocrProgress.percentage ?? (ocrProgress.current / Math.max(ocrProgress.total, 1)) * 100)}% · <span dir="ltr">{ocrProgress.current} / {ocrProgress.total}</span> {ocrProgress.stage === 'solving' || ocrProgress.stage === 'saving' ? (isAr ? 'سؤال' : 'questions') : (isAr ? 'جزء' : 'parts')}
                          </>
                        ) : (
                          isAr ? 'جارٍ العمل، ولم يتحدد عدد الأجزاء بعد' : 'Working, part count not known yet'
                        )}
                      </span>
                    </div>

                    {/* Progress bar */}
                    <div className="w-full h-2.5 bg-slate-100 dark:bg-slate-800 rounded-full overflow-hidden">
                      <div
                        className={`h-full bg-gradient-to-r from-[#007472] to-[#2AC3BB] transition-all duration-300 ease-out ${ocrProgress.total > 0 ? '' : 'motion-safe:animate-pulse opacity-60'}`}
                        style={{ width: `${ocrProgress.total > 0 ? Math.max(0, Math.min(100, ocrProgress.percentage ?? (ocrProgress.current / Math.max(ocrProgress.total, 1)) * 100)) : 100}%` }}
                      />
                    </div>

                    <p className="text-xs font-bold text-slate-700 dark:text-slate-300 leading-relaxed text-right flex items-center justify-end gap-2">
                      <span className="inline-block w-2.5 h-2.5 rounded-full bg-amber-400 motion-safe:animate-ping" />
                      {ocrProgress.message}
                    </p>
                  </>
                )}

                {/* Sub-components tracker: monitors processed, pending and active batches */}
                {ocrBatches && ocrBatches.length > 0 && (
                  <div className="pt-2 border-t border-slate-200 dark:border-slate-800/80 space-y-2.5 text-right" dir="rtl">
                    <label className="text-xs font-black text-slate-600 dark:text-slate-400 flex items-center justify-between">
                      <span className="text-xs text-slate-600 dark:text-slate-400 font-normal">{isAr ? 'مراقبة الاستخراج التتابعي الذكي' : 'Sequential extraction monitor'}</span>
                      <span>{isAr ? 'تتبع استمرار العمل بالأقسام الكلية' : 'Tracking progress across all sections'}</span>
                    </label>

                    <div className="space-y-2">
                      {ocrBatches.map((batch, index) => {
                        const isActive = activeBatchId === batch.id;
                        return (
                          <div

                            className={`flex items-center justify-between p-3 rounded-xl border text-xs transition-all ${
                              isActive
                                ? 'bg-[#007472]/5 border-[#2AC3BB]/40 dark:border-[#2AC3BB]/20 shadow-[0_2px_10px_rgba(0,116,114,0.08)]'
                                : batch.status === 'success'
                                ? 'bg-emerald-500/5 border-emerald-200 dark:border-emerald-950/30'
                                : batch.status === 'error'
                                ? 'bg-rose-500/5 border-rose-200 dark:border-rose-950/30'
                                : 'bg-slate-50/30 border-slate-100 dark:border-slate-800/50 opacity-60'
                            }`} key={batch.id}
                          >
                            <div className="flex items-center gap-2.5">
                              <div className={`w-5 h-5 rounded-full border flex items-center justify-center font-bold text-xs ${
                                isActive
                                  ? 'bg-[#007472]/50 text-white border-[#007472] dark:border-[#2AC3BB] motion-safe:animate-pulse'
                                  : batch.status === 'success'
                                  ? 'bg-emerald-500 text-white border-emerald-500 text-xs'
                                  : batch.status === 'error'
                                  ? 'bg-rose-500 text-white border-rose-500'
                                  : 'bg-slate-100 dark:bg-slate-800 text-slate-400 border-slate-200 dark:border-slate-700'
                              }`}>
                                {batch.status === 'success' ? '' : index + 1}
                              </div>
                              <span className={`font-semibold ${
                                isActive ? 'text-[#007472] dark:text-[#2AC3BB] font-extrabold' : 'text-slate-700 dark:text-slate-300'
                              }`}>
                                {isAr ? batch.nameAr : batch.nameEn}
                              </span>
                            </div>

                            <div className="flex items-center gap-3">
                              {batch.status === 'success' && (
                                <span className="px-2.5 py-0.5 rounded-full bg-emerald-100 dark:bg-emerald-950/50 text-xs font-black text-emerald-600 dark:text-emerald-400">
                                  {isAr ? `تم استخراج ${batch.questionsCount} سؤالاً` : `${batch.questionsCount} questions extracted`}
                                </span>
                              )}
                              {batch.status === 'error' && (
                                <span className="text-xs text-rose-500 font-semibold max-w-[120px] truncate">
                                  {batch.errorMsg || (isAr ? 'فشل الجزء' : 'Section failed')}
                                </span>
                              )}
                              {batch.status === 'pending' && (
                                <span className="text-xs text-slate-400">{isAr ? 'قيد الانتظار' : 'Waiting'}</span>
                              )}

                              {/* Pulsing/bouncy waiting dots (نقاط تطلع وتنزل بتاعت الانتظار) */}
                              {isActive && (
                                <div className="flex items-center gap-1 bg-[#007472]/10 dark:bg-[#007472]/20 px-2.5 py-1 rounded-full">
                                  <span className="w-1.5 h-1.5 rounded-full bg-[#007472] motion-safe:animate-bounce [animation-delay:-0.3s]" />
                                  <span className="w-1.5 h-1.5 rounded-full bg-[#EE8361] motion-safe:animate-bounce [animation-delay:-0.15s]" />
                                  <span className="w-1.5 h-1.5 rounded-full bg-pink-600 motion-safe:animate-bounce" />
                                </div>
                              )}
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  </div>
                )}

                <div className="text-xs text-slate-600 dark:text-slate-400 text-right leading-relaxed pt-1.5 border-t border-slate-200/50 dark:border-slate-800/80">
                  {isAr
                    ? ' بفضل نظام الاستخراج التتابعي الذكي المتوفر لـ Premium، نقسم الأسئلة لجرعات مريحة، مما يمنع انقطاع أو كسل الذكاء الاصطناعي ويأتي بالدروس كاملة.'
                    : ' Sequential processing splits assignments into micro-batches to bypass model limits and ensure full comprehensive coverage of long books.'}
                </div>
              </div>
            )}

            {uploadedFile && (
              <div className="space-y-3" dir="rtl">
                <label className="block text-xs font-black text-slate-600 dark:text-slate-300 border-b border-slate-200/50 dark:border-slate-800 pb-2">
                  {isAr ? 'إعدادات العملية وبدؤها' : 'Process settings and start'}
                </label>
                <div className="uipro-glass-surface backdrop-blur-xl border border-cyan-500/30 dark:border-cyan-500/20 bg-gradient-to-br from-cyan-500/10 via-[#007472]/5 to-transparent p-5 rounded-2xl shadow-sm text-right">
                  <label htmlFor="file-question-count" className="block text-xs font-black text-cyan-800 dark:text-cyan-200">
                    {isAr ? 'عدد الأسئلة: تلقائي أو يدوي' : 'Question count: automatic or manual'}
                  </label>
                  <p className="mt-1 text-xs font-bold leading-5 text-cyan-700/80 dark:text-cyan-300/80">
                    {extractionMode === 'generate'
                      ? (isAr ? 'تلقائي = توليد يغطي كل النقاط القابلة للسؤال في الشرح. اليدوي يحدد عدد الأسئلة الجديدة المطلوب.' : 'Automatic generation covers every testable point in the explanation. Manual sets how many new questions to write.')
                      : (isAr ? 'تلقائي = استخراج كل الأسئلة الموجودة في الملف أو الصورة. اليدوي يحدد العدد الأقصى المستخرج.' : 'Automatic extracts every question in the file or image. Manual sets the maximum number extracted.')}
                  </p>
                  <div className="mt-3">
                    <LiquidGlassSelect
                      id="file-question-count"
                      value={pdfCount}
                      onChange={(val) => setPdfCount(Number(val))}
                      disabled={isProcessingOcr || isGenerating}
                      options={COUNT_OPTIONS_WITH_AUTO.map((opt) => ({
                        value: opt.value,
                        label: opt.value === 0
                          ? (isAr ? ' تلقائي — فحص شامل وتحديد ذكي لعدد الأسئلة' : ' Automatic — comprehensive inspection & smart count')
                          : (isAr ? ` يدوي — ${opt.value} سؤال` : ` Manual — ${opt.value} questions`),
                        description: isAr ? opt.sub : opt.subEn,
                        badge: opt.value === 0 ? (isAr ? 'موصى به' : 'Recommended') : undefined,
                      }))}
                      dir="rtl"
                    />
                  </div>
                </div>
                {/* Organised actions: one primary start for the chosen door,
                    one way out that keeps the draft. */}
                <div className="space-y-3 rounded-2xl border border-slate-200 bg-slate-50/60 p-4 dark:border-slate-800 dark:bg-slate-900/40">
                  <p className="text-xs font-bold leading-6 text-slate-600 dark:text-slate-300">
                    {extractionMode === 'generate'
                      ? (isAr ? `هتولّد أسئلة جديدة من شرح «${uploadedFile.name}»` : `New questions will be generated from “${uploadedFile.name}”`)
                      : (isAr ? `هتستخرج الأسئلة الموجودة في «${uploadedFile.name}» زي ما هي` : `The existing questions in “${uploadedFile.name}” will be extracted as they are`)}
                    {pdfCount > 0
                      ? (isAr ? ` — العدد المطلوب ${pdfCount} سؤال.` : ` — ${pdfCount} questions requested.`)
                      : (isAr ? ' — العدد تلقائي شامل.' : ' — automatic comprehensive count.')}
                  </p>
                  {!aiNameLocked && !title.trim() && (
                    <p className="text-[11px] font-black text-amber-600 dark:text-amber-400" role="note">
                      {isAr ? 'اكتب اسم الاختبار فوق، أو فعّل «ولّد الاسم بالذكاء الاصطناعي»، عشان تقدر تبدأ.' : 'Write the quiz name above, or turn on AI naming, to start.'}
                    </p>
                  )}
                  <div className="flex flex-col-reverse gap-2 sm:flex-row sm:items-center">
                    <button
                      type="button"
                      onClick={closeFilePage}
                      className="inline-flex min-h-11 items-center justify-center rounded-xl border border-slate-200 px-5 text-xs font-black text-slate-600 transition-[background-color,transform] duration-200 hover:bg-white motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-slate-700 dark:text-slate-300 dark:hover:bg-slate-800"
                    >
                      {isAr ? 'إلغاء — المسودة محفوظة' : 'Cancel — draft kept'}
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        if (userPlan === 'Free' && fileUses <= 0) {
                          setShowPaywallOcr(true);
                          return;
                        }
                        handleProcessDocument(extractionMode);
                      }}
                      disabled={isProcessingOcr || isGenerating || (!aiNameLocked && !title.trim())}
                      className={`inline-flex min-h-11 flex-1 items-center justify-center gap-2 rounded-xl px-5 text-sm font-black text-white shadow-md transition-[background-color,transform,opacity] duration-200 motion-safe:active:scale-[0.99] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 disabled:cursor-not-allowed disabled:opacity-50 ${extractionMode === 'generate' ? 'bg-[#007472] hover:bg-[#005e5c] shadow-[#007472]/20' : 'bg-emerald-600 hover:bg-emerald-700 shadow-emerald-600/20'}`}
                    >
                      {isProcessingOcr ? (
                        <>
                          <span className="h-4 w-4 rounded-full border-2 border-white border-t-transparent motion-safe:animate-spin" aria-hidden="true" />
                          <span>{fileProgressTitle(fileRunModeRef.current ?? extractionMode, isAr)}</span>
                        </>
                      ) : (
                        <>
                          {extractionMode === 'generate' && <Star className="h-4 w-4" aria-hidden="true" />}
                          <span>{fileStartLabel(extractionMode, isAr, sourceKind === 'image' ? 'image' : 'file')}</span>
                        </>
                      )}
                    </button>
                  </div>
                </div>
              </div>
            )}
          </div>
        )}

        {/* Panel 3: Manual Editor/Verifier Form (Active edit modes) */}
        {wizardStep === 2 && !quizToEdit && (!routeMethod || routeMethod.isFilePage) && (
          <div data-guide="create-step-2" className="order-2 space-y-4 rounded-[24px] border border-slate-200/70 bg-white/80 p-5 text-right dark:border-slate-700/70 dark:bg-slate-900/60">
            {routeMethodSlug !== 'manual' && (
              <>
                <div className="space-y-2">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <label className="text-xs font-bold text-slate-600 dark:text-slate-400">{isAr ? 'اسم الاختبار' : 'Quiz name'}</label>
                    <button
                      type="button"
                      aria-pressed={aiNameLocked}
                      onClick={() => setAiNameLocked(prev => !prev)}
                      className={`inline-flex min-h-11 items-center gap-1.5 rounded-xl border px-3 text-[11px] font-black transition-[background-color,color,transform] duration-200 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 ${aiNameLocked ? 'border-[#007472] bg-[#007472] text-white dark:border-[#2AC3BB] dark:bg-[#007472]' : 'border-[#007472]/30 bg-[#007472]/5 text-[#007472] hover:bg-[#007472]/10 dark:border-[#2AC3BB]/40 dark:text-[#2AC3BB]'}`}
                    >
                      <Wand2 className="h-3.5 w-3.5" />
                      <span>{aiNameLocked ? (isAr ? 'الاسم هيتولد بالذكاء الاصطناعي — اضغط للإلغاء' : 'AI will name it — tap to cancel') : (isAr ? 'ولّد الاسم بالذكاء الاصطناعي' : 'Generate the name with AI')}</span>
                    </button>
                  </div>
                  <input
                    type="text"
                    value={title}
                    onChange={(e) => setTitle(e.target.value)}
                    disabled={aiNameLocked}
                    dir="auto"
                    placeholder={aiNameLocked ? (activeMode === 'ocr' && extractionMode === 'generate' ? (isAr ? 'الاسم هيتولد بعد توليد الأسئلة من محتواها' : 'The name will be generated from the questions once they are ready') : (isAr ? 'الاسم هيتولد بعد ما الأسئلة تجهز من محتواها' : 'The name will be generated once the questions are ready')) : (isAr ? 'مثال: مراجعة الفصل الثالث' : 'e.g. Chapter 3 review')}
                    className="w-full rounded-[18px] border border-slate-200/80 bg-slate-50/80 px-4 py-3 text-sm font-bold text-slate-800 outline-none transition-[border-color,opacity] duration-200 focus:border-[#007472] disabled:cursor-not-allowed disabled:opacity-60 dark:border-slate-800/80 dark:bg-slate-900/50 dark:text-slate-100"
                  />
                </div>
                <div className="space-y-2">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400">{isAr ? 'وصف قصير' : 'Short description'}</label>
                  <input
                    type="text"
                    value={description}
                    onChange={(e) => setDescription(e.target.value)}
                    dir="auto"
                    placeholder={isAr ? 'سطر واحد يقول الاختبار ده عن إيه' : 'One line on what this quiz is about'}
                    className="w-full rounded-[18px] border border-slate-200/80 bg-slate-50/80 px-4 py-3 text-sm font-bold text-slate-800 outline-none focus:border-[#007472] dark:border-slate-800/80 dark:bg-slate-900/50 dark:text-slate-100"
                  />
                </div>
              </>
            )}
            <p className="text-[11px] font-semibold leading-5 text-slate-500 dark:text-slate-400">
              {aiNameLocked
                ? (isAr ? 'الاسم مقفول وهيتولد بالذكاء الاصطناعي بعد ما الأسئلة تجهز من محتواها. كمّل في نفس الصفحة تحت.' : 'The name is locked and will be generated from the questions once they are ready. Continue below on this page.')
                : (isAr ? 'اكتب الاسم أو فعّل «ولّد الاسم بالذكاء الاصطناعي»، وبعدين كمّل في نفس الصفحة تحت.' : 'Write the name or turn on AI naming, then continue below on this page.')}
            </p>
          </div>
        )}

        {(wizardStep >= 2 || quizToEdit) && activeMode === 'manual' && routeMethodSlug !== 'import' && (
          <div




            className={`space-y-8 ${routeMethod && !quizToEdit ? 'order-3' : ''}`}
          >
            {manualSolveOnlyNotice && (
              <div
                role="alert"
                className="rounded-2xl border-2 border-amber-300 bg-amber-50 px-4 py-4 text-right text-sm font-extrabold leading-7 text-amber-900 shadow-sm dark:border-amber-800 dark:bg-amber-950/30 dark:text-amber-200"
                dir="rtl"
              >
                <div className="flex flex-col items-stretch gap-3">
                  <div className="flex items-start justify-end gap-2">
                    <span className="text-lg" aria-hidden="true"></span>
                    <p>{manualSolveOnlyNotice}</p>
                  </div>
                  <div className="rounded-xl border border-amber-200/80 bg-white/60 p-3 text-xs font-bold leading-6 text-amber-900 dark:border-amber-800/60 dark:bg-amber-950/20 dark:text-amber-100">
                    {incompleteQuestions.length === 0
                      ? 'راجعت الإجابات بنفسك؟ يمكنك اعتمادها صراحةً وحفظ الاختبار الآن.'
                      : `أكمل مراجعة ${incompleteQuestions.length} سؤالًا قبل الاعتماد اليدوي.`}
                  </div>
                  {incompleteQuestions.length > 0 && (
                    <div className="space-y-2">
                      <button
                        type="button"
                        onClick={() => setShowIncompleteQuestions(current => !current)}
                        className="w-full min-h-11 rounded-xl border border-amber-300 bg-amber-100/70 px-4 py-3 text-sm font-black text-amber-900 transition hover:bg-amber-200 dark:border-amber-700 dark:bg-amber-950/40 dark:text-amber-100"
                        aria-expanded={showIncompleteQuestions}
                      >
                        {showIncompleteQuestions ? 'إخفاء الأسئلة غير المكتملة' : `عرض الأسئلة غير المكتملة (${incompleteQuestions.length})`}
                      </button>
                      {showIncompleteQuestions && (
                        <div className="grid max-h-56 gap-2 overflow-y-auto rounded-xl border border-amber-200/80 bg-white/60 p-2 dark:border-amber-800/60 dark:bg-amber-950/20" role="list" aria-label="الأسئلة غير المكتملة">
                          {incompleteQuestions.map(({ index, reason }) => (
                            <button
                              key={index}
                              type="button"
                              role="listitem"
                              onClick={() => scrollToIncompleteQuestion(index)}
                              className="flex min-h-10 items-center justify-between gap-3 rounded-lg border border-amber-200/70 bg-white/70 px-3 py-2 text-right text-xs font-black text-amber-900 transition hover:bg-amber-100 dark:border-amber-800/60 dark:bg-amber-950/30 dark:text-amber-100"
                            >
                              <span>السؤال {index + 1}</span>
                              <span className="font-bold text-amber-700 dark:text-amber-300">
                                {reason === 'empty-option' ? 'يحتاج إكمال خيار' : 'يحتاج تحديد الإجابة'}
                              </span>
                            </button>
                          ))}
                        </div>
                      )}
                    </div>
                  )}
                  <button
                    type="button"
                    disabled={isManuallyConfirmingAnswers || isSaving || getInvalidQuizQuestions(questions).length > 0}
                    onClick={() => void handleConfirmManualAnswersAndSave()}
                    className="min-h-11 rounded-xl bg-amber-600 px-4 py-3 text-sm font-black text-white transition hover:bg-amber-700 disabled:cursor-not-allowed disabled:opacity-50"
                  >
                    {isManuallyConfirmingAnswers ? 'جاري اعتماد الإجابات والحفظ...' : 'اعتماد الإجابات اليدوية وحفظ الاختبار'}
                  </button>
                </div>
              </div>
            )}

            {/* Meta-Info Card and Top Actions */}
            <div className="glass-card p-4 sm:p-8 rounded-[28px] space-y-5 relative overflow-hidden border border-slate-200/60 dark:border-slate-800/70 shadow-xl shadow-slate-950/5">
              <div className="absolute top-[-50px] right-[-50px] w-64 h-64 bg-primary/5 rounded-full blur-[60px] pointer-events-none" />

              <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4 border-b border-slate-100/50 dark:border-slate-800/50 pb-5 relative z-10">
                <div className="flex items-center gap-3" dir="rtl">
                  <span className="p-3 bg-[#007472]/10 dark:bg-[#2AC3BB]/10 text-[#007472] dark:text-[#2AC3BB] rounded-2xl shadow-sm border border-[#007472]/15 dark:border-[#2AC3BB]/20">
                    <FileText className="h-5 w-5" aria-hidden="true" />
                  </span>
                  <div className="text-right">
                    <h3 className="font-display font-black text-xl text-slate-800 dark:text-slate-100 tracking-tight">بيانات وتفاصيل مسودة الاختبار الحالية</h3>
                    <p className="text-xs text-slate-400 mt-0.5 font-medium">تفاصيل الهوية والزمن الموصى لطلابك لحل هذا الاختبار</p>
                  </div>
                </div>

                <div className="flex items-center gap-2 relative z-10">
                  <button
                    type="button"
                    onClick={() => void handlePublishQuiz()}
                    disabled={isSaving}
                    className="flex items-center justify-center gap-2 px-6 py-3 rounded-2xl bg-[#EE8361] hover:from-[#005e5c] hover:to-[#22a19b] text-[#14100c] text-xs font-bold shadow-lg shadow-[#007472]/25 transition-all disabled:opacity-50 cursor-pointer w-full sm:w-auto hover:-translate-y-0.5"
                  >
                    {isSaving ? (
                      <>
                        <div className="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin" />
                        <span>جاري الحفظ...</span>
                      </>
                    ) : (
                      <>
                        <Save className="w-4 h-4" />
                        <span>{quizToEdit ? 'تحديث الاختبار' : 'حفظ ونشر الاختبار'}</span>
                      </>
                    )}
                  </button>
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-5 relative z-10">
                <div className="space-y-2 sm:col-span-2 text-right">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block uppercase tracking-wide px-1">عنوان الاختبار المباشر:</label>
                  <div className="relative">
                    <input
                      type="text"
                      required
                      placeholder="مثال: أسئلة مراجعة الجغرافيا للصف الثالث الثانوي"
                      value={title}
                      onChange={(e) => setTitle(e.target.value)}
                      disabled={aiNameLocked}
                      className="w-full disabled:cursor-not-allowed disabled:opacity-60 bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 pr-12 pl-4 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-[#007472] dark:border-[#2AC3BB] focus:ring-4 focus:ring-[#007472]/10 focus:bg-white dark:focus:bg-slate-900 transition-all font-bold text-right shadow-inner backdrop-blur-sm"
                      dir="rtl"
                    />
                    <FileText className="w-5 h-5 text-[#2AC3BB] absolute right-4 top-1/2 -translate-y-1/2 pointer-events-none" />
                  </div>
                </div>

                <div className="space-y-2 sm:col-span-2 text-right">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block uppercase tracking-wide px-1">وصف الاختبار ومحتوياته (اختياري):</label>
                  <div className="relative">
                    <textarea
                      rows={2}
                      placeholder="وصف موجز يوضح محتوى هذا الاختبار وأهميته للطلاب..."
                      value={description}
                      onChange={(e) => setDescription(e.target.value)}
                      className="w-full bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 pr-12 pl-4 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-[#007472] dark:border-[#2AC3BB] focus:ring-4 focus:ring-[#007472]/10 focus:bg-white dark:focus:bg-slate-900 transition-all font-medium text-right resize-none shadow-inner backdrop-blur-sm"
                      dir="rtl"
                    />
                    <BookOpen className="w-5 h-5 text-[#2AC3BB] absolute right-4 top-6 pointer-events-none" />
                  </div>
                </div>

                <div className="space-y-2 text-right">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block uppercase tracking-wide px-1">اسم صانع الاختبار / المعلم:</label>
                  <div className="relative">
                    <input
                      type="text"
                      placeholder="اسم المعلم أو صانع المحتوى..."
                      value={creatorName}
                      onChange={(e) => setCreatorName(e.target.value)}
                      className="w-full bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 pr-12 pl-4 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-[#007472] dark:border-[#2AC3BB] focus:ring-4 focus:ring-[#007472]/10 focus:bg-white dark:focus:bg-slate-900 transition-all font-bold text-right shadow-inner backdrop-blur-sm"
                      dir="rtl"
                    />
                    <User className="w-5 h-5 text-[#2AC3BB] absolute right-4 top-1/2 -translate-y-1/2 pointer-events-none" />
                  </div>
                </div>

                <div className="space-y-2 text-right">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block uppercase tracking-wide px-1">الحد الزمني للاختبار (0 يعني مفتوح):</label>
                  <div className="relative">
                    <input
                      type="number"
                      min={0}
                      placeholder="0"
                      value={timeLimit || ''}
                      onChange={(e) => setTimeLimit(parseInt(e.target.value) || 0)}
                      className="w-full bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 pr-12 pl-4 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-[#007472] dark:border-[#2AC3BB] focus:ring-4 focus:ring-[#007472]/10 focus:bg-white dark:focus:bg-slate-900 transition-all font-mono font-bold text-right shadow-inner backdrop-blur-sm"
                      dir="rtl"
                    />
                    <Clock className="w-5 h-5 text-[#2AC3BB] absolute right-4 top-1/2 -translate-y-1/2 pointer-events-none" />
                  </div>
                </div>

                <div className="space-y-2 sm:col-span-2 text-right">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block uppercase tracking-wide px-1">
                    تصنيف وتبويب هذا الاختبار :
                  </label>
                  <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
                    <div className="relative">
                      <LiquidGlassSelect
                        value={showCustomCategoryInput ? 'new' : category}
                        onChange={(val) => {
                          if (val === 'new') {
                            setShowCustomCategoryInput(true);
                            setCategory('');
                          } else {
                            setShowCustomCategoryInput(false);
                            setCategory(String(val));
                          }
                        }}
                        options={[
                          ...availableCategories.map((catName) => ({
                            value: catName,
                            label: catName === 'عام' ? 'مجلد عام' : catName,
                            icon: <FolderOpen className="h-4 w-4" aria-hidden="true" />,
                          })),
                          {
                            value: 'new',
                            label: 'تصنيف جديد غير موجود...',
                            description: 'إنشاء تصنيف وتبويب مخصص جديد',
                          },
                        ]}
                        leftIcon={<Tag className="w-4 h-4" />}
                        size="lg"
                        dir="rtl"
                      />
                    </div>

                    {showCustomCategoryInput && (
                      <div className="relative animate-fade-in flex gap-2">
                        <input
                          type="text"
                          placeholder="اكتب اسم التصنيف الجديد هنا..."
                          value={newCustomCategory}
                          onChange={(e) => {
                            setNewCustomCategory(e.target.value);
                            setCategory(e.target.value.trim());
                          }}
                          className="w-full bg-slate-50/80 dark:bg-slate-900/50 border border-[#2AC3BB] dark:border-[#2AC3BB]/40 pr-12 pl-4 py-4 rounded-[20px] outline-none text-sm text-slate-800 dark:text-slate-100 focus:border-[#007472] dark:border-[#2AC3BB] focus:ring-4 focus:ring-[#007472]/10 focus:bg-white dark:focus:bg-slate-900 transition-all font-bold text-right shadow-inner"
                          dir="rtl"
                        />
                        <button
                          type="button"
                          onClick={() => {
                            const trimmed = newCustomCategory.trim();
                            if (trimmed) {
                              if (!availableCategories.includes(trimmed)) {
                                setAvailableCategories((prev) => [...prev, trimmed]);
                              }
                              setCategory(trimmed);
                              setNewCustomCategory('');
                              setShowCustomCategoryInput(false);
                            }
                          }}
                          className="bg-[#007472] hover:bg-[#005e5c] text-white text-xs px-4 py-2 rounded-xl font-bold transition-all shrink-0 cursor-pointer"
                        >
                          إضافة
                        </button>
                      </div>
                    )}
                  </div>
                </div>

                {/* Essay Grading Mode Option */}
                <div className="space-y-2 sm:col-span-2 text-right">
                  <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block uppercase tracking-wide px-1">
                    {isAr ? 'نظام تصحيح الأسئلة المقالية (إن وُجدت) :' : 'Essay Questions Evaluation System:'}
                  </label>
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                    <button
                      type="button"
                      onClick={() => setEssayGradingMode('manual')}
                      className={`p-4 rounded-2xl border text-right transition-all flex flex-col gap-1.5 cursor-pointer ${
                        essayGradingMode === 'manual'
                          ? 'border-primary bg-primary/10 shadow-xs text-slate-900 dark:text-white ring-2 ring-primary/30'
                          : 'border-slate-200 dark:border-[#2AC3BB]/20 bg-white dark:bg-[#072424] text-slate-700 dark:text-slate-300 hover:border-primary/40'
                      }`}
                    >
                      <div className="flex items-center justify-between w-full">
                        <span className="font-black text-sm flex items-center gap-2">
                          <User className="w-4 h-4 text-[#007472] dark:text-[#2AC3BB]" />
                          <span>{isAr ? 'تصحيح يدوي من منشئ الاختبار (موصى به)' : 'Manual Review by Creator'}</span>
                        </span>
                        {essayGradingMode === 'manual' && (
                          <span className="text-xs bg-primary text-white font-black px-2 py-0.5 rounded-full">
                            {isAr ? 'مُفعّل' : 'Active'}
                          </span>
                        )}
                      </div>
                      <p className="text-xs text-slate-500 dark:text-slate-400 leading-relaxed font-medium">
                        {isAr
                          ? 'تظهر النتيجة للطالب «بانتظار مراجعة المنشئ»، ويقوم المعلم بمراجعة الإجابات المكتوبة ورصد الدرجة يدويًا.'
                          : 'Student sees "Pending Creator Review" and creator grades written answers manually.'}
                      </p>
                    </button>

                    <button
                      type="button"
                      onClick={() => setEssayGradingMode('ai')}
                      className={`p-4 rounded-2xl border text-right transition-all flex flex-col gap-1.5 cursor-pointer ${
                        essayGradingMode === 'ai'
                          ? 'border-primary bg-primary/10 shadow-xs text-slate-900 dark:text-white ring-2 ring-primary/30'
                          : 'border-slate-200 dark:border-[#2AC3BB]/20 bg-white dark:bg-[#072424] text-slate-700 dark:text-slate-300 hover:border-primary/40'
                      }`}
                    >
                      <div className="flex items-center justify-between w-full">
                        <span className="font-black text-sm flex items-center gap-2">
                          <Bot className="w-4 h-4 text-[#007472] dark:text-[#2AC3BB]" />
                          <span>{isAr ? 'تصحيح فوري بالذكاء الاصطناعي (AI)' : 'Instant AI Grading'}</span>
                        </span>
                        {essayGradingMode === 'ai' && (
                          <span className="text-xs bg-primary text-white font-black px-2 py-0.5 rounded-full">
                            {isAr ? 'مُفعّل' : 'Active'}
                          </span>
                        )}
                      </div>
                      <p className="text-xs text-slate-500 dark:text-slate-400 leading-relaxed font-medium">
                        {isAr
                          ? 'يقوم الذكاء الاصطناعي بتقييم إجابة الطالب المقالية فورياً واحتساب الدرجة تلقائياً عند التسليم.'
                          : 'AI automatically grades essay answers against model answer upon submission.'}
                      </p>
                    </button>
                  </div>
                </div>

                {/* Advanced publishing settings */}
                <details open className="sm:col-span-2 rounded-2xl border border-slate-200/60 dark:border-slate-800/80 bg-slate-50/40 dark:bg-slate-950/20 overflow-hidden">
                  <summary className="flex cursor-pointer list-none items-center justify-between gap-3 px-4 py-4 text-right font-black text-sm text-slate-700 dark:text-slate-200 marker:hidden">
                    <span className="flex items-center gap-2"><span className="text-lg"></span> إعدادات النشر والوصول المتقدمة</span>
                    <span className="text-[#007472] dark:text-[#2AC3BB] text-lg transition-transform">⌄</span>
                  </summary>
                  <div className="space-y-3 px-4 pb-4 pt-1 text-right">
                  <label className="text-xs font-black text-slate-700 dark:text-slate-300 block uppercase tracking-wide px-1">
                    {isAr ? 'مسار توزيع وتوجيه نشر الاختبار :' : 'Quiz Publishing Distribution Router:'}
                  </label>
                  <p className="text-xs text-slate-500 px-1">
                    {isAr ? 'حدد النطاق والجمهور المستهدف لتوزيع هذا الاختبار وحصره تلقائياً' : 'Determine the visibility and target sync channel for this quiz deployment'}
                  </p>

                  <div className="grid grid-cols-1 md:grid-cols-3 gap-3 pt-1">
                    {/* Option 1: Public */}
                    <label className={`flex items-start gap-3 p-3.5 rounded-2xl border cursor-pointer transition-all select-none ${
                      distributionRouting === 'public'
                        ? 'bg-primary/10 border-primary text-slate-900 dark:text-white shadow-xs'
                        : 'bg-slate-50/70 dark:bg-slate-900/40 border-slate-200 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:border-slate-300 dark:hover:border-slate-700'
                    }`}>
                      <input
                        type="radio"
                        name="distributionRouting"
                        value="public"
                        checked={distributionRouting === 'public'}
                        onChange={() => setDistributionRouting('public')}
                        className="sr-only"
                      />
                      <div className="flex flex-col text-right w-full" style={{ direction: 'rtl', textAlign: 'right' }}>
                        <span className="text-xs font-black text-slate-900 dark:text-white flex items-center gap-1.5 justify-start">
                          <span className="text-emerald-500"></span>
                          <span>{isAr ? 'نشر عام للجميع' : 'Public Distribution'}</span>
                        </span>
                        <span className="text-xs text-slate-500 dark:text-slate-400 mt-1">
                          {isAr ? 'يكون الاختبار متاحاً للبحث والاستكشاف لجميع الطلاب في المنصة' : 'The quiz will be discoverable on the global public marketplace'}
                        </span>
                      </div>
                    </label>

                    {/* Option 2: Classroom Restricted */}
                    <label className={`flex items-start gap-3 p-3.5 rounded-2xl border cursor-pointer transition-all select-none ${
                      distributionRouting === 'classroom'
                        ? 'bg-primary/10 border-primary text-slate-900 dark:text-white shadow-xs'
                        : 'bg-slate-50/70 dark:bg-slate-900/40 border-slate-200 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:border-slate-300 dark:hover:border-slate-700'
                    }`}>
                      <input
                        type="radio"
                        name="distributionRouting"
                        value="classroom"
                        checked={distributionRouting === 'classroom'}
                        onChange={() => setDistributionRouting('classroom')}
                        className="sr-only"
                      />
                      <div className="flex flex-col text-right w-full" style={{ direction: 'rtl', textAlign: 'right' }}>
                        <span className="text-xs font-black text-slate-900 dark:text-white flex items-center gap-1.5 justify-start">
                          <span className="text-primary"></span>
                          <span>{isAr ? 'فصل دراسي خاص' : 'Classroom Restricted'}</span>
                        </span>
                        <span className="text-xs text-slate-500 dark:text-slate-400 mt-1">
                          {isAr ? 'محصور وموجه فقط للفصول والقاعات الدراسية والطلاب المنضمين بكود' : 'Exclusive to students enrolled in your verified classrooms'}
                        </span>
                      </div>
                    </label>

                    {/* Option 3: Community Group Sync */}
                    <label className={`flex items-start gap-3 p-3.5 rounded-2xl border cursor-pointer transition-all select-none ${
                      distributionRouting === 'community'
                        ? 'bg-primary/10 border-primary text-slate-900 dark:text-white shadow-xs'
                        : 'bg-slate-50/70 dark:bg-slate-900/40 border-slate-200 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:border-slate-300 dark:hover:border-slate-700'
                    }`}>
                      <input
                        type="radio"
                        name="distributionRouting"
                        value="community"
                        checked={distributionRouting === 'community'}
                        onChange={() => setDistributionRouting('community')}
                        className="sr-only"
                      />
                      <div className="flex flex-col text-right w-full" style={{ direction: 'rtl', textAlign: 'right' }}>
                        <span className="text-xs font-black text-slate-900 dark:text-white flex items-center gap-1.5 justify-start">
                          <span className="text-pink-500"></span>
                          <span>{isAr ? 'مزامنة مجتمعية' : 'Community Group Sync'}</span>
                        </span>
                        <span className="text-xs text-slate-500 dark:text-slate-400 mt-1">
                          {isAr ? 'يتم بث ومشاركة الاختبار مباشرة في ساحات نقاش مجموعات الاهتمام' : 'Broadcasting straight into public and private interest circle feeds'}
                        </span>
                      </div>
                    </label>
                  </div>

                  {distributionRouting === 'classroom' && (
                    <div className="mt-4 p-4 rounded-2xl bg-slate-500/5 border border-slate-200 dark:border-slate-800 text-right space-y-3" style={{ direction: 'rtl' }}>
                      <div className="flex items-center justify-between flex-row-reverse">
                        <label className="text-xs font-black text-slate-700 dark:text-slate-300 flex items-center gap-2">
                          <span className="text-lg"></span>
                          <span>{isAr ? 'اختر الفصل الدراسي المستهدف لنشر الاختبار:' : 'Select the target classroom to publish the quiz:'}</span>
                        </label>
                        {loadingClassrooms && (
                          <span className="text-xs text-slate-400 animate-pulse">{isAr ? 'جاري جلب الفصول...' : 'Loading classrooms...'}</span>
                        )}
                      </div>

                      {(() => {
                        const myClassrooms = classrooms.filter((c: any) => {
                          const isOwner = c.createdBy === userId;
                          return isOwner || isAdmin;
                        });

                        return myClassrooms.length > 0 ? (
                          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 mt-2">
                            {myClassrooms.map((c: any) => {
                              const isSelected = selectedClassroomId === c.id;
                              return (
                                <div
                                  onClick={() => setSelectedClassroomId(c.id)}
                                  className={`p-3.5 rounded-2xl border cursor-pointer transition-all text-right select-none ${
                                    isSelected
                                      ? 'bg-primary/10 border-primary text-slate-900 dark:text-white shadow-xs'
                                      : 'bg-slate-50/70 dark:bg-slate-900/40 border-slate-200 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:border-slate-300 dark:hover:border-slate-700'
                                  }`} key={c.id}
                                >
                                  <div className="font-black text-xs text-slate-900 dark:text-white flex items-center justify-between flex-row-reverse">
                                    <span>{c.name}</span>
                                    {isSelected && <span className="text-primary text-xs font-bold"> {isAr ? 'محدد' : 'Selected'}</span>}
                                  </div>
                                  <div className="text-xs text-slate-500 dark:text-slate-400 mt-1.5 flex items-center gap-1.5 justify-end">
                                    <span> {c.creatorName}</span>
                                    <span>•</span>
                                    <span> {isAr ? 'كود الفصل:' : 'Code:'} {c.code}</span>
                                  </div>
                                </div>
                              );
                            })}
                          </div>
                        ) : (
                          <div className="p-3.5 rounded-2xl bg-amber-500/10 border border-amber-500/20 text-right text-xs text-amber-200 leading-relaxed">
                            {isAr
                              ? ' لا توجد فصول دراسية تملكها أو تديرها حالياً. لنشر الاختبار في فصل خاص، يجب أولاً إنشاء فصل والبدء كمعلم من صفحة الفصول.'
                              : ' No classrooms owned or managed by you found. To publish a quiz to a private classroom, you must first create a classroom as a teacher from the Classrooms page.'}
                          </div>
                        );
                      })()}
                    </div>
                  )}
                  </div>
                </details>

              </div>
            </div>

            {ocrError && activeMode === 'manual' && renderErrorMsg(ocrError)}

            {generationCoverage && activeMode === 'manual' && (
              <div role="status" className="rounded-2xl border border-amber-300 bg-amber-50 px-4 py-3 text-right text-sm font-bold leading-7 text-amber-900 dark:border-amber-800 dark:bg-amber-950/30 dark:text-amber-200" dir="rtl">
                {(() => {
                  // Three numbers, and the editor's own count beside them: a partial read has to be
                  // visible, and the banner used to describe one pass while the editor held another.
                  const sectionsRead = generationCoverage.sectionsProcessed;
                  const sectionsTotal = generationCoverage.sectionCount;
                  const emptySections = generationCoverage.sectionsEmpty ?? 0;
                  const readPart = sectionsTotal > 0
                    ? `قرأنا ${sectionsRead} من ${sectionsTotal} أجزاء`
                    : `قرأنا الملف`;
                  const emptyPart = emptySections > 0 ? ` (${emptySections} جزء مافيهوش أسئلة)` : '';
                  // A drop only helps the reader with its reason attached: telling someone their answers were
                  // unclear when most of them were duplicates sends them looking for a fault the file does not have.
                  const dropReasons: any = generationCoverage.droppedByReason || {};
                  const dropReasonParts: string[] = [];
                  const addDropReason = (count: number, sentence: string) => { if (count > 0) dropReasonParts.push(`${count} ${sentence}`); };
                  addDropReason(dropReasons.duplicates || 0, 'سؤال مكرر');
                  addDropReason(dropReasons.notInSource || 0, 'سؤال نصّه مش في قراءة الملف');
                  addDropReason((dropReasons.tooFewOptions || 0) + (dropReasons.unresolvableAnswerKey || 0), 'سؤال إجابته مش واضحة');
                  addDropReason(dropReasons.unsupportedGrounding || 0, 'سؤال إجابته مش مدعومة بنص الملف');
                  const droppedPart = generationCoverage.questionsDropped > 0
                    ? (dropReasonParts.length
                      ? ` اتشال ${generationCoverage.questionsDropped} سؤال: ${dropReasonParts.join('، ')}.`
                      : ` اتشال ${generationCoverage.questionsDropped} سؤال.`)
                    : '';
                  // A dropped part is a hole in the count, and the reader has to hear it in the same
                  // breath as the number, not find it out from a short quiz later.
                  const failedPart = generationCoverage.sectionsFailed > 0
                    ? ` ${generationCoverage.sectionsFailed} جزء ماقرأناهوش، فأسئلته ناقصة من العدد ده — جرّب ترفع الملف تاني.`
                    : '';
                  // A run that wants to explain itself says it in its own words: the scanned-file
                  // sentence lives here, and it used to stop at the console.
                  const noticePart = (generationCoverage.warnings || []).map(warning => ` ${warning}`).join('');
                  // One number, the published one, which this component keeps equal to the editor's
                  // own array. The editor count is not printed beside it any more: there is only one.
                  return `${readPart}${emptyPart} وأعدنا ${generationCoverage.questionsReturned} سؤالًا.${droppedPart}${failedPart}${noticePart} راجعهم قبل الحفظ.`;
                })()}
              </div>
            )}

            {verifiedQuestionsCount !== null && !postExtractionSolvePending && !manualSolveOnlyNotice && (
              <div className="rounded-[28px] border border-emerald-200/70 bg-emerald-50/80 p-5 shadow-sm dark:border-emerald-900/50 dark:bg-emerald-950/20" dir="rtl">
                <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
                  <div className="flex items-start gap-3 text-right">
                    <span className="mt-0.5 flex h-10 w-10 shrink-0 items-center justify-center rounded-2xl bg-emerald-500 text-white shadow-md shadow-emerald-500/20">
                      <Check className="h-5 w-5" />
                    </span>
                    <div>
                      <p className="text-sm font-black text-emerald-800 dark:text-emerald-300">
                        {aiSavedQuizId ? 'تم حل الاختبار وحفظه بعد التحقق' : 'تم التحقق من الإجابات داخل المحرر'}
                      </p>
                      <p className="mt-1 text-xs font-bold leading-6 text-emerald-700/80 dark:text-emerald-300/80">
                        تم تثبيت إجابات {generationCoverage?.questionsReturned ?? verifiedQuestionsCount} سؤالًا داخل المحرر. راجع الاختيارات الخضراء أو عدّلها يدويًا قبل النشر النهائي.
                      </p>
                    </div>
                  </div>
                  {aiSavedQuizId && (
                    <span className="shrink-0 rounded-full bg-white/80 px-3 py-2 text-xs font-black text-emerald-700 shadow-sm dark:bg-slate-900/50 dark:text-emerald-300">
                      محفوظ · {aiSavedQuizId}
                    </span>
                  )}
                </div>
                {extractedSourcePreview && (
                  <div className="mt-4 border-t border-emerald-200/70 pt-4 dark:border-emerald-900/50">
                    <p className="mb-2 text-xs font-black text-emerald-800 dark:text-emerald-300">صورة الملف المصدر</p>
                    <QuestionMedia
                      src={extractedSourcePreview.url}
                      alt={`معاينة الملف المصدر: ${extractedSourcePreview.name}`}
                      eager
                      className="max-h-56 w-full rounded-2xl border border-emerald-200/70 bg-white/70 object-contain p-2 shadow-sm dark:border-emerald-900/50 dark:bg-slate-900/40"
                      containerClassName="w-full"
                    />
                  </div>
                )}
              </div>
            )}

            {/* Questions list array */}
            <div className="space-y-6">
              <div className="glass-card bg-slate-50/50 dark:bg-slate-900/30 p-5 rounded-[28px] border border-slate-200/50 dark:border-slate-700/50 space-y-4 sm:space-y-0 sm:flex sm:items-center sm:justify-between shadow-sm backdrop-blur-sm">
                <div className="flex flex-col gap-1.5 text-right">
                  <div className="flex items-center gap-2.5 justify-end sm:justify-start flex-row-reverse sm:flex-row">
                    <div className="w-3 h-3 rounded-full bg-[#007472]/50 animate-pulse shadow-[0_0_8px_rgba(42,195,187,0.5)]" />
                    <h3 className="font-display font-black text-sm text-slate-800 dark:text-slate-100 uppercase tracking-wide">
                      الأسئلة المدرجة في مسودتك الآن ({questions.length})
                    </h3>
                  </div>
                  <p className="text-xs text-slate-500 font-medium">
                    يمكنك تعديل محتوى أو إجابات أو خيارات أي سؤال بشكل يدوي مباشر أدناه
                  </p>
                </div>
                <div className="flex flex-wrap items-center gap-3 justify-center sm:justify-end">
                  <button
                    type="button"
                    onClick={handleAiSolve}
                    disabled={aiSolveBusy || aiSolveTargetIndexes.length === 0}
                    className="flex items-center gap-2 text-xs text-white bg-[#007472] hover:bg-[#005f5d] disabled:opacity-40 py-3 px-5 rounded-[18px] font-bold transition-all cursor-pointer shadow-sm"
                    title="حل الأسئلة غير المحلولة أو المشكوك فيها بالذكاء الاصطناعي"
                  >
                    <Wand2 className="w-4 h-4" />
                    <span>{aiSolveBusy ? 'جارٍ الحل…' : `حل الأسئلة بالذكاء الاصطناعي (${aiSolveTargetIndexes.length})`}</span>
                  </button>
                  {aiSolveProposals.size > 0 && (
                    <button type="button" onClick={() => acceptAiSolve([...aiSolveProposals.keys()])}
                      className="flex items-center gap-2 text-xs text-emerald-700 dark:text-emerald-300 bg-emerald-50 dark:bg-emerald-500/10 py-3 px-5 rounded-[18px] border border-emerald-200 font-bold cursor-pointer">
                      <Check className="w-4 h-4" /><span>قبول كل الاقتراحات ({aiSolveProposals.size})</span>
                    </button>
                  )}
                  <button
                    type="button"
                    onClick={handleAutoDeduplicate}
                    className="flex items-center gap-2 text-xs text-amber-600 dark:text-amber-400 bg-amber-50 dark:bg-amber-500/10 hover:bg-amber-100 dark:hover:bg-amber-500/20 py-3 px-5 rounded-[18px] border border-amber-200/50 dark:border-amber-500/20 font-bold transition-all cursor-pointer hover:scale-105 active:scale-95 shadow-sm"
                    title="تصفية الأسئلة المكررة تلقائياً"
                  >
                    <span className="text-sm"></span>
                    <span>تصفية المكررات تلقائياً</span>
                  </button>
                  <button
                    type="button"
                    onClick={handleAddQuestion}
                    className="flex items-center gap-2 text-xs text-[#007472] dark:text-[#2AC3BB] bg-[#007472]/10 dark:bg-[#007472]/10 dark:bg-[#2AC3BB]/10 hover:bg-[#007472]/15 dark:hover:bg-[#007472]/50/20 py-3 px-5 rounded-[18px] border border-[#007472]/20 dark:border-[#2AC3BB]/20 dark:border-[#007472]/30 dark:border-[#2AC3BB]/30 font-bold transition-all cursor-pointer hover:scale-105 active:scale-95 shadow-sm"
                  >
                    <Plus className="w-4 h-4 stroke-[3]" />
                    <span>إضافة سؤال يدوي جديد</span>
                  </button>
                </div>
              </div>

              {dedupStatus && (
                <div


                  className="p-4 bg-emerald-50/80 dark:bg-emerald-500/10 border border-emerald-200/50 dark:border-emerald-500/20 rounded-[20px] text-xs font-bold text-emerald-600 dark:text-emerald-400 text-center shadow-sm backdrop-blur-sm"
                >
                  {dedupStatus}
                </div>
              )}

              {rowsDroppedNotice && (
                <div role="status" className="rounded-2xl border border-amber-300 bg-amber-50 px-4 py-3 text-right text-sm font-bold leading-7 text-amber-900 dark:border-amber-800 dark:bg-amber-950/30 dark:text-amber-200" dir="rtl">
                  {rowsDroppedNotice}
                </div>
              )}

              <QuestionReviewSummary questions={questions} />
              {aiSolveProgress && (
                <div role="status" className="rounded-2xl border border-teal-200 bg-teal-50 px-4 py-3 text-right text-sm font-bold leading-7 text-teal-900 dark:border-teal-800 dark:bg-teal-950/30 dark:text-teal-100" dir="rtl">{aiSolveProgress}</div>
              )}

              {questions.map((question, qIdx) => {
                const hasText = question.text.trim().length > 0;
                const hasValidAnswer = getInvalidQuizQuestions([question]).length === 0;
                const reviewFlags = questionReviewFlags(question);
                const needsAttention = reviewFlags.some(f => f === 'needs-review' || f === 'no-key' || f === 'unclear' || f === 'language');
                // Chips are mutually exclusive states: a row still flagged
                // for review is never also «جاهز ومكتمل».
                const isComplete = hasText && hasValidAnswer && !needsAttention;
                return (
                  <div

                    id={`quiz-question-${qIdx}`}
                    className="group glass-card border border-slate-200/50 dark:border-slate-700/50 p-4 sm:p-8 rounded-[28px] min-w-0 shadow-sm hover:shadow-lg hover:border-primary/30 transition-all duration-300 relative overflow-hidden flex flex-col gap-6 text-right" key={question.id || qIdx}
                  >
                    {/* Visual side accent border */}
                    <div
                      className={`absolute top-0 right-0 h-full w-[6px] rounded-r-full transition-all duration-300 shadow-md ${
                        question.type === 'mcq' ? 'bg-[#007472] shadow-[#007472]/30' :
                        question.type === 'tf' ? 'bg-pink-500 shadow-pink-500/30' :
                        'bg-amber-500 shadow-amber-500/30'
                      }`}
                    />

                    {/* Floating Number and Delete Control */}
                    <div className="flex flex-wrap items-start justify-between gap-3 pb-4 border-b border-slate-200/40 dark:border-slate-800/60">
                      <div className="flex flex-wrap items-center gap-2 min-w-0 flex-1">
                        <span className="flex shrink-0 items-center justify-center font-display font-black text-sm bg-white dark:bg-slate-800 text-slate-800 dark:text-slate-100 w-10 h-10 rounded-full border border-slate-200/60 dark:border-slate-700 shadow-sm shadow-black/5">
                          {qIdx + 1}
                        </span>
                        <span className={`inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-extrabold rounded-xl font-sans whitespace-normal text-center leading-5 ${
                          question.type === 'mcq' ? 'bg-[#007472]/5 dark:bg-[#2AC3BB]/10 text-[#007472] dark:text-[#2AC3BB] border border-[#007472]/15 dark:border-[#2AC3BB]/20' :
                          question.type === 'tf' ? 'bg-pink-50 dark:bg-pink-500/10 text-pink-600 dark:text-pink-400 border border-pink-100 dark:border-pink-500/20' :
                          'bg-amber-50 dark:bg-amber-500/10 text-amber-600 dark:text-amber-400 border border-amber-100 dark:border-amber-500/20'
                        }`}>
                          {question.type === 'mcq' && <span> اختيار من متعدد (MCQ)</span>}
                          {question.type === 'tf' && <span> صح أو خطأ (True / False)</span>}
                          {question.type === 'essay' && <span> سؤال مقالي (Essay)</span>}
                        </span>

                        <span className={`inline-flex items-center text-xs font-bold px-3 py-1.5 rounded-xl border whitespace-normal text-center leading-5 ${
                          isComplete ? 'bg-emerald-50/50 dark:bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 border-emerald-200/50' : 'bg-rose-50/50 dark:bg-rose-500/10 text-rose-600 dark:text-rose-400 border-rose-200/50'
                        }`}>
                          {isComplete ? ' جاهز ومكتمل' : needsAttention ? ' محتاج مراجعة' : hasText ? ' يحتاج إجابة مؤكدة' : ' مسودة فارغة'}
                        </span>

                        {reviewFlags.filter(flag => !(needsAttention && flag === 'needs-review')).map((flag) => (
                          <span
                            key={flag}
                            data-review-flag={flag}
                            className={`inline-flex items-center text-[11px] font-bold px-2.5 py-1 rounded-lg border whitespace-normal text-center leading-5 ${
                              flag === 'needs-review' || flag === 'no-key'
                                ? 'bg-amber-50/70 dark:bg-amber-500/10 text-amber-700 dark:text-amber-300 border-amber-200/60 dark:border-amber-500/20'
                                : 'bg-slate-50/70 dark:bg-slate-800/40 text-slate-500 dark:text-slate-400 border-slate-200/60 dark:border-slate-700/60'
                            }`}
                          >
                            {REVIEW_FLAG_LABELS[flag].ar}
                          </span>
                        ))}
                      </div>

                      <button
                        type="button"
                        disabled={questions.length === 1}
                        onClick={() => handleDeleteQuestion(qIdx)}
                        className="p-2.5 rounded-xl text-red-500 bg-red-50 dark:bg-red-500/10 border border-transparent hover:border-red-200 dark:hover:border-red-500/30 disabled:opacity-30 disabled:bg-transparent transition-all cursor-pointer hover:scale-105 active:scale-95"
                        title="حذف هذا السؤال"
                      >
                        <Trash2 className="w-4 h-4" />
                      </button>
                    </div>

                    {aiSolveProposals.has(qIdx) && (
                      <div className="rounded-2xl border border-teal-300 bg-teal-50 px-4 py-3 text-right dark:border-teal-700 dark:bg-teal-950/40" dir="rtl">
                        <p className="text-sm font-black text-teal-900 dark:text-teal-100">اقتراح الذكاء الاصطناعي: {aiSolveProposals.get(qIdx)!.correctAnswer}</p>
                        {aiSolveProposals.get(qIdx)!.explanation && <p className="mt-1 text-xs font-bold leading-6 text-teal-800/80 dark:text-teal-200/80">{aiSolveProposals.get(qIdx)!.explanation}</p>}
                        <p className="mt-1 text-[11px] font-bold text-teal-700/70 dark:text-teal-300/70">ده اقتراح للمراجعة، مش إجابة مؤكدة من الملف.</p>
                        <div className="mt-3 flex flex-wrap gap-2">
                          <button type="button" onClick={() => acceptAiSolve([qIdx])} className="rounded-xl bg-emerald-600 px-4 py-2 text-xs font-black text-white cursor-pointer">قبول الاقتراح</button>
                          <button type="button" onClick={() => rejectAiSolve([qIdx])} className="rounded-xl border border-slate-300 px-4 py-2 text-xs font-black text-slate-600 dark:border-slate-600 dark:text-slate-300 cursor-pointer">رفض</button>
                        </div>
                      </div>
                    )}

                    {/* Question Fields Form */}
                    <div className="space-y-5 pt-1">
                      <div className="flex flex-col lg:flex-row lg:items-start gap-4">

                        <div className="flex-1 space-y-2">
                          <label className="text-xs font-bold text-slate-600 dark:text-slate-400 uppercase tracking-wide px-1">نص السؤال المباشر:</label>
                          <textarea
                            required
                            rows={3}
                            placeholder="مثال: أي من المحيطات التالية هو الأكبر مساحة على كوكب الأرض؟"
                            value={question.text ?? ''}
                            onChange={(e) => handleQuestionChange(qIdx, { text: e.target.value })}
                            dir="auto"
                            style={{ unicodeBidi: 'plaintext' }}
                            className="w-full min-w-0 bg-slate-50/80 dark:bg-slate-900/50 border border-slate-200/80 dark:border-slate-800/80 px-4 py-3.5 rounded-[20px] outline-none text-sm leading-7 text-slate-800 dark:text-slate-100 focus:border-[#007472] focus:ring-4 focus:ring-[#007472]/10 focus:bg-white dark:focus:bg-slate-900 transition-all font-bold shadow-inner [field-sizing:content] max-h-48 overflow-y-auto resize-y"
                          />
                        </div>

                        <div className="space-y-2 font-sans w-full lg:w-[220px] shrink-0">
                          <label className="text-xs font-bold text-slate-600 dark:text-slate-400 uppercase tracking-wide px-1">نوع السؤال:</label>
                          <LiquidGlassSelect
                            size="sm"
                            value={question.type}
                            onChange={(val) => {
                              const newType = val as 'mcq' | 'tf' | 'essay';
                              const newOptions = newType === 'tf' ? ['صح', 'خطأ'] : newType === 'essay' ? [] : ['', '', '', ''];
                              // The type change used to write the field's placeholder sentence into
                              // correctAnswer, which shipped a fake model answer, and it forced
                              // correctIndex 0 on every type. The answer stays empty until a person
                              // picks one, and an mcq keeps its first option as the default.
                              handleQuestionChange(qIdx, {
                                type: newType,
                                options: newOptions,
                                correctIndex: newType === 'mcq' ? 0 : -1,
                                correctAnswer: ''
                              });
                            }}
                            options={[
                              { value: 'mcq', label: ' اختيار من متعدد (MCQ)' },
                              { value: 'tf', label: ' صح أو خطأ (True / False)' },
                              { value: 'essay', label: ' سؤال مقالي إنشائي (Essay)' },
                            ]}
                            dir="rtl"
                          />
                        </div>

                      </div>

                      {/* Options Grid based on choice type */}
                      {question.type === 'mcq' ? (
                        <div className="space-y-3 font-sans pt-1">
                          <label className="text-xs font-bold text-slate-600 dark:text-slate-400 uppercase tracking-wide px-1">
                            الخيارات المتاحة (يرجى اختيار الجواب الصحيح عبر الضغط على دائرة التفعيل الخضراء):
                          </label>

                          <div className="grid grid-cols-1 sm:grid-cols-2 gap-4" dir="rtl">
                            {question.options.map((option, optIdx) => {
                              const isCorrect = question.correctIndex === optIdx;
                              return (
                                <div

                                  className={`flex items-center gap-2.5 px-3.5 py-3.5 rounded-[20px] border transition-all duration-300 shadow-sm min-w-0 ${
                                    isCorrect
                                      ? 'bg-emerald-50 dark:bg-emerald-500/10 border-emerald-400 dark:border-emerald-500/50 shadow-emerald-500/10 ring-1 ring-emerald-500/20'
                                      : 'bg-slate-50/80 dark:bg-slate-900/50 border-slate-200/80 dark:border-slate-800/80 hover:border-slate-300 dark:hover:border-slate-700 backdrop-blur-sm'
                                  }`}
                                >
                                  <button
                                    type="button"
                                    onClick={() => handleQuestionChange(qIdx, { correctIndex: optIdx })}
                                    className={`w-6 h-6 rounded-full border-[2.5px] flex items-center justify-center cursor-pointer transition-all shrink-0 ${
                                      isCorrect ? 'border-emerald-500 bg-emerald-500 text-white shadow-md shadow-emerald-500/20' : 'border-slate-300 dark:border-slate-600 hover:border-emerald-400 bg-white dark:bg-slate-800'
                                    }`}
                                    title="تحديد كإجابة صحيحة"
                                  >
                                    {isCorrect && (
                                      <svg className="w-3 h-3 fill-current" viewBox="0 0 20 20">
                                        <path d="M0 11l2-2 5 5L18 3l2 2L7 18z" />
                                      </svg>
                                    )}
                                  </button>
                                  <input
                                    type="text"
                                    placeholder={`الخيار ${optIdx + 1}...`}
                                    value={option ?? ''}
                                    onChange={(e) => handleOptionChange(qIdx, optIdx, e.target.value)}
                                    dir="auto"
                                    style={{ unicodeBidi: 'plaintext' }}
                                    className={`flex-1 min-w-0 bg-transparent outline-none text-sm font-semibold transition-all ${
                                      isCorrect ? 'text-emerald-900 dark:text-emerald-100 placeholder-emerald-700/40 dark:placeholder-emerald-300/40' : 'text-slate-800 dark:text-slate-200 placeholder-slate-400 dark:placeholder-slate-500'
                                    }`}
                                  />
                                  <span className={`text-[11px] font-bold select-none shrink-0 whitespace-nowrap rounded-full px-2 py-1 ${
                                    isCorrect ? 'bg-emerald-500 text-white' : 'text-slate-400'
                                  }`}>
                                    {isCorrect ? 'الجواب الصحيح' : `الخيار ${String.fromCharCode(65 + optIdx)}`}
                                  </span>
                                </div>
                              );
                            })}
                          </div>
                        </div>
                      ) : question.type === 'tf' ? (
                        <div className="space-y-3 font-sans pt-1">
                          <label className="text-xs font-bold text-slate-600 dark:text-slate-400 uppercase tracking-wide px-1">توزيع الخيارات وتعيين الجواب السليم:</label>
                          <div className="flex items-center gap-4">
                            {[
                              { label: 'صَح (True)', val: 0 },
                              { label: 'خطَأ (False)', val: 1 }
                            ].map((tfOpt) => {
                              const isSelected = question.correctIndex === tfOpt.val;
                              return (
                                <button

                                  type="button"
                                  onClick={() => handleQuestionChange(qIdx, { correctIndex: tfOpt.val })}
                                  className={`flex-1 flex items-center justify-center gap-2 py-4 rounded-[20px] font-bold text-sm border shadow-sm transition-all duration-300 cursor-pointer ${
                                    isSelected
                                      ? (tfOpt.val === 0 ? 'bg-emerald-50 dark:bg-emerald-500/10 border-emerald-400 text-emerald-700 dark:text-emerald-400 shadow-emerald-500/10 ring-1 ring-emerald-500/20 scale-[1.02]'
                                                   : 'bg-red-50 dark:bg-rose-500/10 border-red-400 text-red-700 dark:text-rose-400 shadow-rose-500/10 ring-1 ring-rose-500/20 scale-[1.02]')
                                      : 'bg-slate-50/80 dark:bg-slate-900/50 border-slate-200/80 dark:border-slate-800/80 text-slate-500 hover:bg-slate-100 hover:border-slate-300 backdrop-blur-sm'
                                  }`}
                                >
                                  <div className={`w-4 h-4 rounded-full border-[2.5px] flex items-center justify-center ${
                                    isSelected
                                      ? (tfOpt.val === 0 ? 'border-emerald-500 bg-emerald-500' : 'border-red-500 bg-red-500')
                                      : 'border-slate-400'
                                  }`}>
                                    {isSelected && <div className="w-1.5 h-1.5 bg-white rounded-full" />}
                                  </div>
                                  <span>{tfOpt.label}</span>
                                </button>
                              );
                            })}
                          </div>
                        </div>
                      ) : (
                        <div className="space-y-3 font-sans pt-1 text-right">
                          <label className="text-xs font-bold text-slate-600 dark:text-slate-400 uppercase tracking-wide px-1">الإجابة النموذجية المرجعية (للتقييم الذاتي للطلاب):</label>
                          <textarea
                            placeholder="اكتب الجواب الكامل أو المعاير النموذجية لمراجعتها ذاتياً عند الانتهاء..."
                            value={question.correctAnswer || ''}
                            onChange={(e) => handleQuestionChange(qIdx, { correctAnswer: e.target.value })}
                            dir="auto"
                            style={{ unicodeBidi: 'plaintext' }}
                            rows={3}
                            className="w-full bg-emerald-50/50 dark:bg-emerald-900/10 border border-emerald-200 dark:border-emerald-900/30 px-5 py-4 rounded-[20px] outline-none text-sm text-emerald-900 dark:text-emerald-100 focus:border-emerald-500 focus:ring-4 focus:ring-emerald-500/10 transition-all font-semibold resize-none shadow-inner backdrop-blur-sm text-right leading-relaxed"
                          />
                        </div>
                      )}

                      {/* Image Attachment (PDF OCR crop or Manual upload) */}
                      <div className="space-y-2 pt-1">
                        <label className="text-xs font-bold text-slate-600 dark:text-slate-400 block text-right uppercase tracking-wide px-1">صورة توضيحية أو رسم بياني مرافق (اختياري):</label>

                        {question.imageUrl ? (
                          <div className="relative group w-fit max-w-sm mx-auto border border-[#007472]/20 dark:border-[#2AC3BB]/30 p-2.5 rounded-[24px] bg-slate-50/80 dark:bg-slate-900/60 shadow-md">
                              <QuestionMedia
                                src={question.imageUrl}
                                alt={isAr ? 'صورة توضيحية للسؤال' : 'Question illustration'}
                                eager
                                className="max-h-48 rounded-[16px]"
                                containerClassName="mx-auto max-w-full"
                              />
                            <button
                              type="button"
                              onClick={() => handleQuestionChange(qIdx, { imageUrl: '' })}
                              className="absolute -top-3 -left-3 bg-red-50 dark:bg-rose-500/10 hover:bg-red-100 dark:hover:bg-rose-500/20 border border-red-200 dark:border-rose-500/30 text-red-600 dark:text-rose-400 p-2.5 rounded-full shadow-md transition-all cursor-pointer hover:scale-110 active:scale-95 z-20 backdrop-blur-md"
                              title="حذف الصورة المرفقة"
                            >
                              <Trash2 className="w-4 h-4" />
                            </button>
                          </div>
                        ) : (
                          <div className="flex items-center justify-center border-2 border-dashed border-slate-300 dark:border-slate-700 p-6 rounded-[24px] bg-slate-50/50 hover:bg-slate-100 dark:bg-slate-800/30 dark:hover:bg-slate-800/80 transition-all duration-300 group hover:border-[#2AC3BB]/50 dark:hover:border-[#007472]/50 dark:border-[#2AC3BB]/50 backdrop-blur-sm">
                            <label className="flex flex-col items-center gap-2 cursor-pointer w-full text-center">
                              <div className="w-12 h-12 rounded-full bg-[#007472]/10 dark:bg-[#007472]/20 flex items-center justify-center mb-1 group-hover:scale-110 transition-transform duration-300 shadow-inner">
                                <ImageIcon className="w-5 h-5 text-[#007472] dark:text-[#2AC3BB]" />
                              </div>
                              <span className="text-sm font-bold text-slate-600 dark:text-slate-300 group-hover:text-[#007472] dark:group-hover:text-[#2AC3BB] transition-colors">اضغط لإدراج أو سحب صورة لهذا السؤال</span>
                              <span className="text-xs text-slate-500 dark:text-slate-500 font-medium tracking-wide border px-3 py-1 rounded-full border-slate-200 dark:border-slate-700 bg-white/50 dark:bg-slate-900/50">PNG, JPG, GIF, AVIF</span>
                              <input
                                type="file"
                                accept="image/*"
                                onChange={async (e) => {
                                  const file = e.target.files?.[0];
                                  if (file) {
                                    try {
                                      const compressedImage = await prepareQuestionImage(file);
                                      handleQuestionChange(qIdx, { imageUrl: compressedImage });
                                    } catch (err) {
                                      console.error('Failed to convert image:', err);
                                      setSaveError(isAr ? 'تعذر تجهيز الصورة. اختر صورة JPG أو PNG أصغر ثم حاول مرة أخرى.' : 'Could not prepare the image. Choose a smaller JPG or PNG and try again.');
                                    }
                                    // Permit choosing the same file again after
                                    // a failed attempt or after replacing it.
                                    e.currentTarget.value = '';
                                  }
                                }}
                                className="hidden"
                              />
                            </label>
                          </div>
                        )}
                      </div>

                      {/* Explanations section */}
                      <div className="space-y-2 pt-2 border-t border-slate-200/50 dark:border-slate-800/60 mt-3">
                        <label className="text-xs font-bold text-slate-600 dark:text-slate-400 uppercase tracking-wide px-1">شرح وتوضيح تعليمي مفصّل للجواب الصحيح (اختياري، يظهر للطالب كإفادة):</label>
                        <textarea
                          rows={2}
                          placeholder="مثال: يمثل المحيط الهادئ ثلث مساحة الكرة الأرضية الإجمالية..."
                          value={question.explanation || ''}
                          onChange={(e) => handleQuestionChange(qIdx, { explanation: e.target.value })}
                          className="w-full bg-[#007472]/5 dark:bg-[#007472]/15 border border-[#007472]/20 dark:border-[#2AC3BB]/20 px-5 py-4 rounded-[20px] outline-none text-sm text-slate-900 dark:text-[#FCF6EE] focus:border-[#007472] dark:focus:border-[#2AC3BB] focus:ring-4 focus:ring-[#007472]/10 transition-all font-semibold resize-none shadow-inner backdrop-blur-sm text-right leading-relaxed"
                        />
                      </div>

                    </div>
                  </div>
                );
              })}
            </div>

            {saveError && (
              <div className="flex justify-end">
                <button type="button" onClick={() => { setSaveError(null); void handlePublishQuiz(); }} className="mb-2 rounded-xl border border-rose-300 px-3 py-1.5 text-[11px] font-black text-rose-700 hover:bg-rose-50 dark:border-rose-700 dark:text-rose-300">حاول تاني</button>
              </div>
            )}
            {saveError && (
              <div className="p-4 rounded-xl bg-red-50 dark:bg-red-950/20 text-red-600 dark:text-red-400 text-xs font-medium">
                {saveError}
              </div>
            )}

            <div className="flex flex-col sm:flex-row items-center gap-3 justify-center sm:justify-between mt-8 mb-4">
              <button
                type="button"
                onClick={handleAddQuestion}
                className="px-6 py-3 rounded-2xl border border-slate-200 dark:border-slate-700 text-slate-700 dark:text-slate-300 text-sm font-semibold hover:bg-slate-50 dark:hover:bg-slate-800 transition-all cursor-pointer w-full sm:w-auto flex items-center justify-center gap-2"
              >
                <span>إضافة سؤال جديد</span>
              </button>

              <button
                type="button"
                onClick={() => void handlePublishQuiz()}
                disabled={isSaving}
                className="flex items-center justify-center gap-2 px-8 py-3.5 rounded-2xl bg-primary hover:bg-primary-hover text-white text-xs sm:text-sm font-bold shadow-lg shadow-primary/30 transition-all disabled:opacity-50 cursor-pointer w-full sm:w-auto"
              >
                {isSaving ? (
                  <>
                    <div className="w-5 h-5 border-2 border-white border-t-transparent rounded-full animate-spin" />
                    <span>جاري الحفظ...</span>
                  </>
                ) : (
                  <>
                    <Save className="w-4 h-4" />
                    <span>{quizToEdit ? 'تحديث ونشر الاختبار' : 'حفظ ونشر الاختبار النهائي'}</span>
                  </>
                )}
              </button>
            </div>

          </div>
        )}



      {/* Google Drive Real File Picker Modal */}
      <DrivePicker
        isOpen={isDrivePickerOpen}
        onClose={() => setIsDrivePickerOpen(false)}
        onFileSelected={(file) => {
          processSelectedFile(file);
          setIsDrivePickerOpen(false);
        }}
        lang={isAr ? 'ar' : 'en'}
      />

    </div>
    </>
  );
}
