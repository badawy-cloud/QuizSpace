import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { getQuizzes, createQuiz, deleteQuiz, updateQuiz } from '../lib/db';
import { Quiz, GeneratedQuiz } from '../types';

/**
 * How long a loaded catalog is reused before it is read again.
 *
 * Five minutes, not one: the read is the heaviest thing an idle page does, and a new quiz reaches
 * the page through the invalidation on publish or the refetch on focus long before this timer is
 * what decides it.
 */
export const QUIZZES_STALE_MS = 5 * 60_000;
import { generateWithOpenRouter } from '../services/openrouterService';
import { hasRealContent, hasUnexpectedForeignLanguage, lacksArabicContent, normalizeArabicGeneratedQuiz, requiresArabicGeneration } from '../lib/quizLanguageValidation';

function normalizeAnswer(value: unknown): string {
  return String(value ?? '')
    .normalize('NFKC')
    .replace(/[\u064B-\u065F\u0670]/g, '')
    .replace(/[.,،؛:!?؟"'`()\[\]{}]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLocaleLowerCase();
}

function inferCorrectIndex(correctAnswer: unknown, options: string[]): number | undefined {
  const answer = normalizeAnswer(correctAnswer);
  if (!answer) return undefined;
  const exactIndex = options.findIndex(option => normalizeAnswer(option) === answer);
  if (exactIndex >= 0) return exactIndex;
  if (options.length === 2) {
    if (['صح', 'صحيح', 'true', 'yes', 'نعم'].includes(answer)) return 0;
    if (['خطأ', 'خاطئ', 'false', 'no', 'لا'].includes(answer)) return 1;
  }
  return undefined;
}

// Helper for static schema validation
export function validateAndCleanQuiz(data: any): GeneratedQuiz {
  if (!data || typeof data !== 'object') {
    throw new Error('Data is not a valid object');
  }

  const title = typeof data.title === 'string' && data.title.trim() ? data.title.trim() : 'اختبار أكاديمي مخصص';
  const description = typeof data.description === 'string' && hasRealContent(data.description) ? data.description.trim() : 'اختبار تم توليده بواسطة الذكاء الاصطناعي';

  if (!data.questions || !Array.isArray(data.questions) || data.questions.length === 0) {
    throw new Error('Questions array must be a non-empty array');
  }

  const cleanedQuestions = data.questions.map((q: any, index: number) => {
    if (!q || typeof q !== 'object') {
      throw new Error(`Question at index ${index} is not an object`);
    }

    if (!q.text || typeof q.text !== 'string' || !hasRealContent(q.text)) {
      throw new Error(`Question at index ${index} lacks a valid text prompt`);
    }

    const type = (q.type === 'mcq' || q.type === 'tf' || q.type === 'essay') ? q.type : 'mcq';
    
    let options: string[] = [];
    let correctIndex = 0;
    let correctAnswer: string | undefined = undefined;

    if (type === 'mcq') {
      const candidateOptions = Array.isArray(q.options)
        ? q.options.map((opt: any) => String(opt || '').trim()).filter(hasRealContent)
        : [];
      // Never invent placeholder options («خيّار أ»…) and then point the answer
      // key at one: a card the provider left without two real, distinct
      // options is unusable, and the unresolved check below rejects it
      // instead of saving a question nobody can answer.
      const seenOptions = new Set<string>();
      options = candidateOptions.filter((option) => {
        const key = normalizeAnswer(option);
        if (seenOptions.has(key)) return false;
        seenOptions.add(key);
        return true;
      });
      const suppliedIndex = typeof q.correctIndex === 'number' && Number.isInteger(q.correctIndex)
        ? q.correctIndex
        : -1;
      const suppliedAnswer = suppliedIndex >= 0 && suppliedIndex < candidateOptions.length
        ? candidateOptions[suppliedIndex]
        : undefined;
      const inferredIndex = inferCorrectIndex(suppliedAnswer, options)
        ?? inferCorrectIndex(q.correctAnswer, options);
      correctIndex = options.length >= 2 ? (inferredIndex ?? -1) : -1;
    } else if (type === 'tf') {
      options = ['صح', 'خطأ'];
      const suppliedIndex = typeof q.correctIndex === 'number' && Number.isInteger(q.correctIndex)
        ? q.correctIndex
        : -1;
      const inferredIndex = inferCorrectIndex(q.correctAnswer, options);
      correctIndex = suppliedIndex === 0 || suppliedIndex === 1
        ? suppliedIndex
        : inferredIndex ?? -1;
    } else {
      // Essay questions are assessed separately and do not need selectable options.
      correctAnswer = typeof q.correctAnswer === 'string' && hasRealContent(q.correctAnswer) ? q.correctAnswer.trim() : '';
      if (!correctAnswer) throw new Error(`Essay question at index ${index} lacks a model answer`);
    }

    return {
      text: q.text.trim(),
      ...(typeof q.coverageId === 'string' && q.coverageId.trim() ? { coverageId: q.coverageId.trim() } : {}),
      type,
      options,
      correctIndex,
      correctAnswer,
      explanation: typeof q.explanation === 'string' ? q.explanation.trim() : '',
      imageUrl: typeof q.imageUrl === 'string' ? q.imageUrl.trim() : '',
    };
  });

  const unresolvedObjectiveQuestions = cleanedQuestions.filter((question) =>
    question.type !== 'essay' && (question.correctIndex < 0 || question.correctIndex >= question.options.length)
  );
  if (unresolvedObjectiveQuestions.length > 0) {
    throw new Error('لا يمكن حفظ اختبار موضوعي بدون مفتاح إجابة موثوق. اختر وضع التوليد الذكي أو أضف الإجابات الصحيحة إلى الملف.');
  }

  return {
    title,
    description,
    questions: cleanedQuestions,
  };
}

// Races a promise against a timeout. If the timeout wins, we move on to the
// next provider in generateQuizWithFallback instead of waiting indefinitely
// (the original request may still finish in the background, but we stop
// caring about it — this only prevents the UI from hanging on it).
function withTimeout<T>(promise: Promise<T>, ms: number, label: string): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      reject(new Error(`${label} timed out after ${ms / 1000}s`));
    }, ms);
    promise.then(
      (value) => { clearTimeout(timer); resolve(value); },
      (err) => { clearTimeout(timer); reject(err); }
    );
  });
}

// The Worker owns provider fallback and can spend up to 30 seconds per model.
// A shorter UI race rejects a still-valid request and leaves it running, which
// is the source of intermittent "request cancelled" reports under load.
const PROVIDER_TIMEOUT_MS = 165_000;

export async function generateQuizWithFallback(
  topic: string,
  amount: number,
  alreadyGeneratedQuestions?: string[],
  automatic = false,
): Promise<GeneratedQuiz> {
  const enforceArabic = requiresArabicGeneration(topic);
  const providers = [
    { key: 'inception', run: () => generateWithOpenRouter(topic, amount, alreadyGeneratedQuestions, automatic) },
  ];

  const errors: string[] = [];
  for (const provider of providers) {
    // A wrong-language or punctuation-only reply is a provider miss, not a
    // quiz: retry it (with the language demand restated) instead of
    // sanitising it into empty questions in the editor.
    for (let attempt = 1; attempt <= 3; attempt += 1) {
      try {
        console.log(`Attempting Quiz generation with ${provider.key}...`);
        const result = await withTimeout(provider.run(), PROVIDER_TIMEOUT_MS, provider.key);
        const cleaned = validateAndCleanQuiz(result);
        if (enforceArabic && lacksArabicContent(cleaned)) {
          throw new Error('Generated quiz is not in Arabic although the topic is Arabic');
        }
        const languageSafe = enforceArabic ? normalizeArabicGeneratedQuiz(cleaned) : cleaned;
        if (enforceArabic && hasUnexpectedForeignLanguage(languageSafe)) {
          throw new Error('Generated quiz contains unexpected foreign-language text');
        }
        console.log(`${provider.key} Quiz Generation succeeded and passed schema validation!`);
        return languageSafe;
      } catch (err: any) {
        const errMsg = err.message || err;
        console.warn(`${provider.key} Generation failed:`, errMsg);
        errors.push(`${provider.key}: ${errMsg}`);
      }
    }
  }

  throw new Error(`Failed to generate quiz with any AI service. Detail logs:\n${errors.join('\n')}`);
}

export const generateInstantQuiz = generateQuizWithFallback;

export function useQuizzes() {
  const queryClient = useQueryClient();

  // Fetch quizzes with real-time freshness settings
  const { data: quizzes = [], isLoading, error, refetch } = useQuery<Quiz[]>({
    queryKey: ['quizzes'],
    queryFn: getQuizzes,
    // A published quiz is not live data. Polling this list every minute cost every open page a
    // full catalog read - measured at 2.2 s of database work - so an idle tab asked for it sixty
    // times an hour for nothing. Publishing invalidates this key directly, and coming back to the
    // tab refetches, so a new quiz still shows up without the timer; the timer is the backstop for
    // a tab left open, not the way new quizzes arrive.
    staleTime: QUIZZES_STALE_MS,
    refetchOnWindowFocus: true, // Auto refetch when window gets focus
    refetchInterval: QUIZZES_STALE_MS,
  });


  // Mutation to create a quiz
  const createMutation = useMutation({
    mutationFn: createQuiz,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['quizzes'] });
    },
  });

  // Mutation to update a quiz
  const updateMutation = useMutation({
    mutationFn: ({ id, quiz }: { id: string; quiz: Partial<Quiz> }) => updateQuiz(id, quiz),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['quizzes'] });
    },
  });

  // Mutation to delete a quiz
  const deleteMutation = useMutation({
    mutationFn: deleteQuiz,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['quizzes'] });
    },
  });

  return {
    quizzes,
    isLoadingQuizzes: isLoading,
    error,
    refetchQuizzes: refetch,
    createQuiz: createMutation.mutateAsync,
    isCreatingQuiz: createMutation.isPending,
    updateQuiz: updateMutation.mutateAsync,
    isUpdatingQuiz: updateMutation.isPending,
    deleteQuiz: deleteMutation.mutateAsync,
    isDeletingQuiz: deleteMutation.isPending,
    generateQuizWithFallback,
    generateInstantQuiz,
  };
}
