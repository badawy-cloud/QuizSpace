export type SaveValidationQuestion = {
  type?: string;
  options?: unknown;
  correctIndex?: unknown;
};

export type InvalidQuizQuestion = {
  index: number;
  reason: 'missing-answer' | 'empty-option' | 'too-few-options';
};

export function getInvalidQuizQuestions(questions: SaveValidationQuestion[]): InvalidQuizQuestion[] {
  return questions.reduce<InvalidQuizQuestion[]>((invalid, question, index) => {
    if (question.type === 'essay') return invalid;
    const options = Array.isArray(question.options) ? question.options : [];
    // A question with no choices is not a question a student can answer. Extraction now keeps such a
    // row - flagged - instead of dropping it silently, because a paper that comes back one question
    // short is worse than a paper that asks for the missing choices. The flag is for the person
    // fixing the extraction; it must never reach the person taking the quiz, so save and publish
    // refuse it here.
    if (options.length < 2) {
      invalid.push({ index, reason: 'too-few-options' });
      return invalid;
    }
    if (options.some(option => typeof option !== 'string' || !option.trim())) {
      invalid.push({ index, reason: 'empty-option' });
      return invalid;
    }
    if (!Number.isInteger(question.correctIndex) || (question.correctIndex as number) < 0 || (question.correctIndex as number) >= options.length) {
      invalid.push({ index, reason: 'missing-answer' });
    }
    return invalid;
  }, []);
}

export function countVerifiedQuizQuestions(questions: SaveValidationQuestion[]): number {
  return questions.length - getInvalidQuizQuestions(questions).length;
}
