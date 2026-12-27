import type { Question } from '../types';

export type AnswerReview = {
  questionIndex?: number;
  index?: number;
  questionNumber?: number;
  number?: number;
  correctIndex?: number;
  selectedIndex?: number;
  optionIndex?: number;
  answerIndex?: number;
  correctAnswer?: string;
  explanation?: string;
  evidence?: string;
};

// Reasoning-capable models may emit stray balanced or unbalanced brackets
// before the actual answer. Scan every balanced candidate instead of trusting
// the first bracket in the response.
function findBalancedJsonCandidates(value: string): string[] {
  const candidates: string[] = [];
  let searchFrom = 0;
  while (searchFrom < value.length) {
    const relativeStart = value.slice(searchFrom).search(/[\[{]/);
    if (relativeStart < 0) break;
    const start = searchFrom + relativeStart;
    const stack: string[] = [];
    let inString = false;
    let escaped = false;
    let end = -1;
    let mismatched = false;
    for (let index = start; index < value.length; index += 1) {
      const char = value[index];
      if (inString) {
        if (escaped) escaped = false;
        else if (char === '\\') escaped = true;
        else if (char === '"') inString = false;
        continue;
      }
      if (char === '"') {
        inString = true;
        continue;
      }
      if (char === '{' || char === '[') stack.push(char);
      else if (char === '}' || char === ']') {
        const expected = char === '}' ? '{' : '[';
        if (stack.pop() !== expected) { mismatched = true; break; }
        if (stack.length === 0) { end = index; break; }
      }
    }
    if (!mismatched && end >= 0) candidates.push(value.slice(start, end + 1));
    searchFrom = start + 1;
  }
  return candidates;
}

function extractReviews(value: unknown, depth = 0): AnswerReview[] | null {
  if (depth > 6) return null;
  if (Array.isArray(value)) return value as AnswerReview[];
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (!trimmed) return null;
    const candidates = [trimmed, ...findBalancedJsonCandidates(trimmed)].filter((candidate, index, all): candidate is string => Boolean(candidate) && all.indexOf(candidate) === index);
    for (const candidate of candidates) {
      try {
        const parsed = JSON.parse(candidate) as unknown;
        const reviews = extractReviews(parsed, depth + 1);
        if (reviews) return reviews;
      } catch {
        // Try the next wrapper/candidate.
      }
    }
    return null;
  }
  if (!value || typeof value !== 'object') return null;
  const record = value as Record<string, unknown>;
  if (Array.isArray(record.answers)) return record.answers as AnswerReview[];
  const nestedKeys = ['result', 'data', 'text', 'content', 'output', 'response', 'message', 'body'];
  for (const key of nestedKeys) {
    const reviews = extractReviews(record[key], depth + 1);
    if (reviews) return reviews;
  }
  return null;
}

export function parseAnswerReviews(text: string): AnswerReview[] {
  const cleaned = text.replace(/```(?:json)?/gi, '').replace(/```/g, '').trim();
  const candidates = [cleaned, ...findBalancedJsonCandidates(cleaned)].filter((candidate, index, all): candidate is string => Boolean(candidate) && all.indexOf(candidate) === index);

  for (const candidate of candidates) {
    try {
      const firstParse = JSON.parse(candidate) as unknown;
      const reviews = extractReviews(firstParse);
      if (reviews) return reviews;
    } catch {
      // Try the next balanced candidate before reporting an invalid response.
    }
  }
  throw new Error('لم تُرجع مرحلة حل الاختبار نتيجة JSON صالحة.');
}

export function normalizeReviewAnswer(value: unknown): string {
  return String(value ?? '')
    .normalize('NFKC')
    .replace(/[\u064B-\u065F\u0670]/g, '')
    .replace(/^(?:option|answer|الإجابة|الاختيار)\s*/i, '')
    .replace(/^[a-dأ-د1-4]\s*[).:\-]\s*/i, '')
    .replace(/[.,،؛:!?؟"'`()\[\]{}]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLocaleLowerCase();
}

export interface SourceKeyResult {
  questions: Question[];
  /** Rows the key answered. */
  matched: number;
  /** Rows whose existing answer the key replaced. */
  overridden: number;
  /** Rows left alone because the row carried no number of its own. */
  unnumbered: number;
  /** How many numbers the parsed key covered, whether or not any row used them. */
  keyEntries: number;
  /** Set when the key was refused outright, and why. */
  refusedReason?: 'ambiguous-order' | 'duplicate-number' | 'sparse-key';
}

export function applySourceAnswerKey(questions: Question[], sourceText: string): SourceKeyResult {
  const marker = sourceText.search(/(?:answer\s*key|مفتاح\s*(?:الإجابة|الإجابات)|نموذج\s+الإجابة)/i);
  // Some exam PDFs place the answer immediately after each question instead
  // of adding a separate answer-key section, for example: "Answer: Option B
  // for question 17." Read that explicit form too; it avoids unnecessary AI
  // verification calls and is still strictly source-grounded.
  const answerKey = (marker >= 0 ? sourceText.slice(marker) : sourceText).replace(/[()[\]{}]/g, ' ');
  const letterToIndex: Record<string, number> = { a: 0, b: 1, c: 2, d: 3, أ: 0, ب: 1, ج: 2, د: 3 };
  const answerMap = new Map<number, number>();
  // A grid prints its cells in one of two orders, and which one it is decides every pairing in it:
  // «1 أ» pairs the number before its letter, «أ 1» pairs it after. Reading the wrong order shifts the
  // whole table by one cell - his paper's grid reads «أ 41 | أ 31 | … | أ 1 | د 42 …», and read
  // number-first it gave question 1 the letter meant for 11, which re-answered 39 rows of 47 in the
  // editor. So both orders are counted and the one the page actually prints wins.
  const numberFirst = /(?:^|[\s,;|])(?:q(?:uestion)?\s*)?(\d{1,3})\s*(?:[:.)-]|\s+)\s*(?:answer\s*)?([a-dأ-د1-4])(?=\s|$|[,;|])/gi;
  const letterFirst = /(?:^|[\s,;|])([a-dأ-د])\s*[).:-]?\s*(\d{1,3})(?=\s|$|[,;|])/gi;
  // An answer printed beside its own question needs no grid and no order decision.
  const inlineAnswerPattern = /answer\s*:\s*(?:option\s*)?([a-dأ-د1-4])\s*(?:for\s+(?:question\s*)?)?(\d{1,4})/gi;
  for (const match of answerKey.matchAll(inlineAnswerPattern)) {
    const questionNumber = Number(match[2]);
    const rawOption = match[1].toLocaleLowerCase();
    const optionIndex = /^[1-4]$/.test(rawOption) ? Number(rawOption) - 1 : letterToIndex[rawOption];
    if (Number.isInteger(questionNumber) && Number.isInteger(optionIndex)) answerMap.set(questionNumber - 1, optionIndex);
  }
  const countOf = (pattern: RegExp) => Array.from(answerKey.matchAll(pattern)).length;
  const letterFirstCount = countOf(letterFirst);
  const numberFirstCount = countOf(numberFirst);
  // A grid that reads equally well both ways has not told us which way it reads. Refusing is the
  // correct answer: the worker's answers are already right more often than a guess is.
  if (!answerMap.size && !letterFirstCount && !numberFirstCount) {
    return { questions: questions.map(question => ({ ...question })), matched: 0, overridden: 0, unnumbered: 0, keyEntries: answerMap.size, refusedReason: 'ambiguous-order' };
  }
  if (!answerMap.size && letterFirstCount === numberFirstCount) {
    return { questions: questions.map(question => ({ ...question })), matched: 0, overridden: 0, unnumbered: 0, keyEntries: answerMap.size, refusedReason: 'ambiguous-order' };
  }
  const order = letterFirstCount > numberFirstCount
    ? { pattern: letterFirst, numberGroup: 2, letterGroup: 1 }
    : { pattern: numberFirst, numberGroup: 1, letterGroup: 2 };
  let duplicateNumber = false;
  for (const match of answerKey.matchAll(order.pattern)) {
    const questionNumber = Number(match[order.numberGroup]);
    const rawOption = String(match[order.letterGroup]).toLocaleLowerCase();
    const optionIndex = /^[1-4]$/.test(rawOption) ? Number(rawOption) - 1 : letterToIndex[rawOption];
    if (!Number.isInteger(questionNumber) || !Number.isInteger(optionIndex)) continue;
    const prior = answerMap.get(questionNumber - 1);
    if (prior !== undefined && prior !== optionIndex) duplicateNumber = true;
    if (prior === undefined) answerMap.set(questionNumber - 1, optionIndex);
  }
  if (duplicateNumber) {
    return { questions: questions.map(question => ({ ...question })), matched: 0, overridden: 0, unnumbered: 0, keyEntries: answerMap.size, refusedReason: 'duplicate-number' };
  }
  const highest = Math.max(0, ...Array.from(answerMap.keys()).map(key => key + 1));
  if (!answerMap.size || answerMap.size < Math.ceil(highest * 0.8)) {
    return { questions: questions.map(question => ({ ...question })), matched: 0, overridden: 0, unnumbered: 0, keyEntries: answerMap.size, refusedReason: 'sparse-key' };
  }


  // The key is indexed by the paper's own numbers, so it can only speak to rows that carry them. A row
  // set with a repeated number (his paper came back 1, 1, 3 … 8 … 8) cannot be keyed at all: the paper's
  // answer for "8" belongs to one of two rows and there is no way to tell which. Refusing leaves the
  // worker's answers alone, which is the right outcome - tonight the worker was 48 of 50 right and a
  // key applied to those numbers took it to 44.
  const rowNumbers = questions.map(question => Number((question as any)?.number)).filter(value => Number.isInteger(value) && value > 0);
  if (new Set(rowNumbers).size !== rowNumbers.length) {
    return { questions: questions.map(question => ({ ...question })), matched: 0, overridden: 0, unnumbered: 0, keyEntries: answerMap.size, refusedReason: 'duplicate-number' };
  }
  // The key is indexed by the paper's own question numbers, so a row is answered by the number it
  // carries - never by where it sits in the batch. A row with no number of its own gets nothing: a
  // position is not an identity, and tonight a whole paper was re-answered because a position was
  // treated as one.
  let matched = 0;
  let overridden = 0;
  let unnumbered = 0;
  const next = questions.map((question: any) => {
    const own = Number(question?.number);
    if (!Number.isInteger(own) || own <= 0) { unnumbered += 1; return { ...question }; }
    const correctIndex = answerMap.get(own - 1);
    if (question.type === 'essay' || correctIndex === undefined || correctIndex >= question.options.length) return { ...question };
    if (Number.isInteger(question.correctIndex) && question.correctIndex >= 0 && question.correctIndex !== correctIndex) overridden += 1;
    matched += 1;
    return {
      ...question,
      correctIndex,
      correctAnswer: question.options[correctIndex],
    };
  });
  return { questions: next, matched, overridden, unnumbered, keyEntries: answerMap.size };
}

export function normalizeSingleQuestionReviewResponse(responseText: string, absoluteQuestionIndex: number, sourceQuestionNumber?: number): string {
  try {
    const reviews = parseAnswerReviews(responseText);
    if (reviews.length !== 1) return responseText;
    const review = reviews[0];
    const rawIndex = Number(review.questionIndex ?? review.index ?? review.questionNumber ?? review.number);
    const expectedAbsoluteNumber = absoluteQuestionIndex + 1;
    const matchesKnownQuestion = rawIndex === expectedAbsoluteNumber || (Number.isInteger(sourceQuestionNumber) && rawIndex === sourceQuestionNumber);
    if (rawIndex === 1 || !matchesKnownQuestion) return responseText;
    return JSON.stringify({ answers: [{ ...review, questionIndex: 1 }] });
  } catch {
    return responseText;
  }
}

export function applyVerifiedAnswerReviews(questions: Question[], responseText: string, options: { allowPartial?: boolean } = {}): Question[] {
  const next = questions.map(question => ({ ...question }));
  const reviews = parseAnswerReviews(responseText);
  const reviewedIndexes = new Set<number>();

  const rawQuestionIndexes = reviews
    .map(review => Number(review.questionIndex ?? review.index ?? review.questionNumber ?? review.number))
    .filter(Number.isInteger);
  const usesZeroBasedQuestionNumbers = rawQuestionIndexes.includes(0) && !rawQuestionIndexes.includes(questions.length);

  for (const review of reviews) {
    const rawIndex = Number(review.questionIndex ?? review.index ?? review.questionNumber ?? review.number);
    const questionIndex = Number.isInteger(rawIndex)
      ? (usesZeroBasedQuestionNumbers ? rawIndex : rawIndex - 1)
      : -1;
    const question = next[questionIndex];
    if (!question) {
      throw new Error('مرحلة حل الاختبار أعادت رقم سؤال غير صالح.');
    }
    if (question.type === 'essay') continue;
    if (reviewedIndexes.has(questionIndex)) {
      throw new Error('مرحلة حل الاختبار أعادت إجابة مكررة لسؤال واحد.');
    }

    const returnedAnswer = normalizeReviewAnswer(review.correctAnswer);
    const optionLabel = returnedAnswer.length === 1 ? { a: 0, b: 1, c: 2, d: 3, أ: 0, ب: 1, ج: 2, د: 3 }[returnedAnswer] : undefined;
    let correctIndex = Number(review.correctIndex ?? review.selectedIndex ?? review.optionIndex ?? review.answerIndex);
    if (!Number.isInteger(correctIndex) || correctIndex < 0 || correctIndex >= question.options.length) {
      correctIndex = optionLabel ?? question.options.findIndex(option => normalizeReviewAnswer(option) === returnedAnswer);
    }
    if (!Number.isInteger(correctIndex) || correctIndex < 0 || correctIndex >= question.options.length) continue;
    // The compact answer-review contract intentionally returns only correctIndex.
    // If the provider also sends answer text, cross-check it; otherwise the strictly
    // range-checked index is the authoritative value and must not be rejected merely
    // because correctAnswer is omitted.
    if (returnedAnswer) {
      const optionAnswer = normalizeReviewAnswer(question.options[correctIndex]);
      if (returnedAnswer !== optionAnswer && optionLabel !== correctIndex) continue;
    }

    reviewedIndexes.add(questionIndex);
    const explanationParts = [review.explanation, review.evidence]
      .filter((part): part is string => typeof part === 'string' && part.trim().length > 0)
      .map(part => part.trim());
    next[questionIndex] = {
      ...question,
      correctIndex,
      correctAnswer: question.options[correctIndex],
      explanation: explanationParts.length > 0 ? explanationParts.join(' — ') : question.explanation,
    };
  }

  const unresolved = next.filter((question, index) =>
    question.type !== 'essay' && (
      !reviewedIndexes.has(index) ||
      question.correctIndex < 0 ||
      question.correctIndex >= question.options.length
    )
  );
  if (unresolved.length > 0 && !options.allowPartial) {
    throw new Error(`تعذر التحقق من إجابات ${unresolved.length} سؤالاً. لم يتم حفظ إجابة تخمينية.`);
  }
  return next;
}
