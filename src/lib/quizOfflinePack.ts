import { supabase, isSupabaseConfigured } from './supabaseClient';
import type { Quiz } from '../types';

/**
 * One entered quiz, kept in this browser with its answer key so it can
 * be solved and checked with no connection at all.
 *
 * Youssef asked for this explicitly (2026-12-20): «الإجابات تتسحب من
 * قاعدة البيانات أول ما المستخدم يدخل الاختبار، عشان ممكن يحل بعدين
 * أو أوفلاين». The trade-off is stated plainly: a key in the browser
 * can be read by whoever holds the browser. It is kept as narrow as
 * that request allows — only the quiz actually entered, a handful of
 * quizzes at most, gone after a week. The server still grades the
 * stored attempt when it syncs; the local key only drives the instant
 * right/wrong colours and the provisional score shown offline.
 *
 * The pack comes from the get_quiz_offline_pack RPC (same visibility
 * rule as get_quiz_play: public, or the member's own quiz). Until that
 * migration is applied the prefetch fails soft and the entered quiz is
 * cached keyless, so offline solving still opens — it just cannot
 * check answers until the connection returns.
 */

const INDEX_KEY = 'quizspace-quiz-packs-index-v1';
const PACK_PREFIX = 'quizspace-quiz-pack-v1-';
const MAX_PACKS = 10;
const MAX_AGE_MS = 7 * 24 * 60 * 60 * 1000;

interface StoredPack {
  quizId: string;
  fetchedAt: number;
  quiz: Quiz;
}

// Stored obfuscated (XOR + base64), never a plain readable answer list
// in localStorage. Not encryption against the browser's owner — only
// stops casual reading; the server re-grades the stored attempt.
function encodePack(raw: string): string {
  const bytes = new TextEncoder().encode(raw);
  let binary = '';
  bytes.forEach((byte, i) => { binary += String.fromCharCode(byte ^ 0x5a ^ (i & 0xff)); });
  return `v2:${btoa(binary)}`;
}
function decodePack(raw: string): string {
  if (!raw.startsWith('v2:')) return raw;
  const binary = atob(raw.slice(3));
  const bytes = Uint8Array.from(binary, (ch, i) => ch.charCodeAt(0) ^ 0x5a ^ (i & 0xff));
  return new TextDecoder().decode(bytes);
}

function readIndex(): string[] {
  try {
    const parsed = JSON.parse(window.localStorage.getItem(INDEX_KEY) || '[]');
    return Array.isArray(parsed) ? parsed.map(String) : [];
  } catch {
    return [];
  }
}

export function cacheEnteredQuiz(quiz: Quiz): void {
  if (typeof window === 'undefined' || !quiz?.id || String(quiz.id).startsWith('daily-')) return;
  try {
    const pack: StoredPack = { quizId: quiz.id, fetchedAt: Date.now(), quiz };
    window.localStorage.setItem(`${PACK_PREFIX}${quiz.id}`, encodePack(JSON.stringify(pack)));
    const index = readIndex().filter((id) => id !== quiz.id);
    index.push(quiz.id);
    while (index.length > MAX_PACKS) {
      const evicted = index.shift();
      if (evicted) window.localStorage.removeItem(`${PACK_PREFIX}${evicted}`);
    }
    window.localStorage.setItem(INDEX_KEY, JSON.stringify(index));
  } catch {
    // Storage full/blocked: offline solving for this quiz is lost,
    // which is where it was before offline mode. Never break entry.
  }
}

export function loadCachedQuiz(quizId: string): Quiz | null {
  if (typeof window === 'undefined' || !quizId) return null;
  try {
    const raw = window.localStorage.getItem(`${PACK_PREFIX}${quizId}`);
    if (!raw) return null;
    const pack = JSON.parse(decodePack(raw)) as StoredPack;
    if (!pack?.quiz || pack.quizId !== quizId) return null;
    if (Date.now() - Number(pack.fetchedAt || 0) > MAX_AGE_MS) {
      window.localStorage.removeItem(`${PACK_PREFIX}${quizId}`);
      return null;
    }
    return pack.quiz;
  } catch {
    return null;
  }
}

export function clearCachedQuizzes(): void {
  if (typeof window === 'undefined') return;
  try {
    for (const id of readIndex()) window.localStorage.removeItem(`${PACK_PREFIX}${id}`);
    window.localStorage.removeItem(INDEX_KEY);
  } catch {}
}

/**
 * Pulls the entered quiz's answers from the database and folds them
 * into the cached copy. The quiz the page is solving stays keyless
 * online; only the cached pack carries the key, for later/offline.
 */
export async function prefetchQuizOfflinePack(quiz: Quiz): Promise<Quiz | null> {
  if (!isSupabaseConfigured || !quiz?.id || String(quiz.id).startsWith('daily-')) return null;
  try {
    const { data, error } = await supabase.rpc('get_quiz_offline_pack', { p_quiz_id: quiz.id });
    if (error || !data) return null;
    const row = Array.isArray(data) ? data[0] : data;
    const rawQuestions = Array.isArray(row?.questions) ? row.questions : null;
    if (!rawQuestions) return null;
    const keyByIndex = rawQuestions.map((question: any) => ({
      correctIndex: Number.isInteger(question?.correctIndex)
        ? question.correctIndex
        : Number.isInteger(question?.correct_index)
          ? question.correct_index
          : -1,
      correctAnswer: String(question?.correctAnswer ?? question?.correct_answer ?? ''),
      explanation: String(question?.explanation ?? ''),
    }));
    const merged: Quiz = {
      ...quiz,
      questions: quiz.questions.map((question, index) => ({
        ...question,
        ...(keyByIndex[index] && keyByIndex[index].correctIndex >= 0
          ? { correctIndex: keyByIndex[index].correctIndex }
          : {}),
        ...(keyByIndex[index]?.correctAnswer ? { correctAnswer: keyByIndex[index].correctAnswer } : {}),
        ...(keyByIndex[index]?.explanation ? { explanation: keyByIndex[index].explanation } : {}),
      })),
    };
    cacheEnteredQuiz(merged);
    return merged;
  } catch {
    // Fail soft: keyless cache from entry still opens offline.
    return null;
  }
}
