/**
 * The plain-text question protocol the owner asked for: `*` opens a question, `+` is one option,
 * `=` marks the correct option against it, a blank line closes the block.
 *
 *   *ما عاصمة آلسعوديه ؟
 *   +الدمام
 *   +الطايف
 *   +الرياض=
 *   +تبوك
 *
 * A plain-text answer carries far more questions per model call than a JSON array, so a whole
 * document can arrive in one or two calls, and the parse is deterministic.
 *
 * Two markers were added for the two types a bare option list cannot express:
 *
 *   *[tf] يقع السد العالي جنوب مدينة أسوان.
 *   +صح=
 *   +خطأ
 *
 *   *[essay] اشرح وظيفتي السد العالي إلى جانب تنظيم المياه.
 *   =تمر المياه عبر الأنفاق إلى التوربينات فتتحول طاقة حركة الماء إلى طاقة كهربائية.
 *
 * The type tag is optional: a reply without one still parses exactly as before, because a provider
 * that ignores the tag must not turn a whole document into zero questions.
 */
/**
 * Only the glyphs that actually mark an answer. A bullet (·, •, ●) or a box (■, ○) is ordinary
 * text in a study sheet, and treating one as a mark both changes the option and loses the key.
 */
const ANSWER_MARK = /[\u2713\u2714\u2611\u2705\u2717\u2718]/u;
const ANSWER_MARK_ALL = /[\u2713\u2714\u2611\u2705\u2717\u2718]/gu;

function hasAnswerMark(value: string): boolean {
  return ANSWER_MARK.test(value);
}

function stripAnswerMark(value: string): string {
  return value.replace(ANSWER_MARK_ALL, ' ').replace(/\s+/gu, ' ').trim();
}

export type TextProtocolType = 'mcq' | 'tf' | 'essay';

/** How the correct answer was established, so the editor can say where a key came from. */
export type AnswerSource = 'marked' | 'key-table' | 'reviewed' | 'none';

export interface TextProtocolQuestion {
  number: number;
  text: string;
  type: TextProtocolType;
  options: string[];
  correctIndex: number;
  correctAnswer: string;
  explanation: string;
  answerSource: AnswerSource;
  /** True when the row needs a person to look at it: no key, or two reads that disagree. */
  reviewRequired: boolean;
}

export interface TextProtocolResult {
  questions: TextProtocolQuestion[];
  /** Questions that arrived with no `=` on any option. They are kept, with the key unset. */
  withoutMarkedAnswer: number;
  /** Lines that were neither a question, an option, nor a continuation of an option. */
  ignoredLines: number;
  /** Essays that arrived with no `=` model answer. Kept, so the editor can ask for one. */
  essaysWithoutModelAnswer: number;
  /** How many rows of each type the reply produced. */
  byType: Record<TextProtocolType, number>;
  /**
   * A block that could not be read as the type it declared, or at all. The rows are not emitted, so
   * a section whose only content failed still retries, and the reason is available instead of silent.
   */
  problems: string[];
}

const QUESTION_LINE = /^\s*\*(.*)$/u;
const TYPED_QUESTION_LINE = /^\s*\*\s*\[\s*(mcq|tf|essay)\s*\]\s*(.*)$/iu;
const OPTION_LINE = /^\s*\+(.*)$/u;
const ANSWER_LINE = /^\s*=(.*)$/u;
const TRUE_FALSE_PAIR = /^(?:صح|صحيح|خطأ|خاطئ|true|false|yes|no|نعم|لا)$/iu;

function clean(value: string): string {
  return value.replace(/\s+/gu, ' ').trim();
}

interface OpenBlock {
  text: string;
  tag: TextProtocolType | null;
  options: string[];
  /** Options that carried a tick or another solution glyph inside their own text. */
  glyphMarked: number[];
  marked: number;
  answer: string[];
  /** The first shape violation seen in this block, reported once. */
  problem: string;
}

function blockProblem(block: OpenBlock, message: string): void {
  if (!block.problem) block.problem = message;
}

/**
 * Reads the plain-text protocol into question rows, tolerating the usual hand-typed variations.
 *
 * The type is the tag when the reply carries one, and otherwise the shape: two or more options is
 * multiple choice, the true/false pair alone is true/false, and no options with a `=` model answer
 * is an essay. That fallback is what keeps an untagged reply parseable.
 */
export function parseTextProtocolQuestions(raw: string): TextProtocolResult {
  const questions: TextProtocolQuestion[] = [];
  const byType: Record<TextProtocolType, number> = { mcq: 0, tf: 0, essay: 0 };
  const problems: string[] = [];
  let withoutMarkedAnswer = 0;
  let essaysWithoutModelAnswer = 0;
  let ignoredLines = 0;
  let current: OpenBlock | null = null;

  const flush = () => {
    if (!current) return;
    const block = current as OpenBlock;
    current = null;
    const text = clean(block.text);
    const options = block.options.map(clean).filter(Boolean);
    const answer = clean(block.answer.join(' '));
    // A tick copied into the option text is a mark, not part of the option. Its position is kept so
    // a sheet whose mark arrived inside the option still yields a key.
    const glyphMarked = block.glyphMarked.filter(index => index < options.length);
    if (!text) {
      problems.push('a question block arrived with no question text');
      return;
    }
    const equalMarked = block.marked >= 0 && block.marked < options.length ? block.marked : -1;
    const markedIndex = equalMarked >= 0 ? equalMarked : (glyphMarked.length === 1 ? glyphMarked[0] : -1);
    const looksTrueFalse = options.length === 2 && options.every(option => TRUE_FALSE_PAIR.test(option));
    const type: TextProtocolType = block.tag
      || (options.length >= 2 ? (looksTrueFalse ? 'tf' : 'mcq') : (answer ? 'essay' : 'mcq'));

    if (type === 'essay') {
      if (options.length) {
        blockProblem(block, 'an essay arrived with options');
      }
      if (block.marked >= 0) {
        blockProblem(block, 'an essay arrived with a marked option');
      }
      if (block.problem) {
        problems.push(`${block.problem}: ${text.slice(0, 60)}`);
        return;
      }
      if (!answer) essaysWithoutModelAnswer += 1;
      questions.push({
        number: questions.length + 1,
        text,
        type: 'essay',
        options: [],
        correctIndex: -1,
        correctAnswer: answer,
        explanation: '',
        answerSource: answer ? 'marked' : 'none',
        reviewRequired: !answer,
      });
      byType.essay += 1;
      return;
    }

    if (answer) {
      blockProblem(block, 'a model answer arrived on a multiple-choice question');
    }
    if (type === 'tf' && options.length !== 2) {
      blockProblem(block, `a true/false question arrived with ${options.length} options`);
    }
    if (options.length < 2) {
      blockProblem(block, 'a question arrived with fewer than two options');
    }
    if (block.problem) {
      problems.push(`${block.problem}: ${text.slice(0, 60)}`);
      return;
    }
    if (markedIndex < 0) withoutMarkedAnswer += 1;
    questions.push({
      number: questions.length + 1,
      text,
      type,
      options,
      correctIndex: markedIndex,
      correctAnswer: markedIndex >= 0 ? options[markedIndex] : '',
      explanation: '',
      answerSource: markedIndex >= 0 ? 'marked' : 'none',
      reviewRequired: markedIndex < 0,
    });
    byType[type] += 1;
  };

  for (const line of String(raw ?? '').split(/\r?\n/)) {
    const typed = line.match(TYPED_QUESTION_LINE);
    if (typed) {
      flush();
      current = { text: typed[2], tag: typed[1].toLowerCase() as TextProtocolType, options: [], glyphMarked: [], marked: -1, answer: [], problem: '' };
      continue;
    }
    const questionMatch = line.match(QUESTION_LINE);
    if (questionMatch) {
      flush();
      current = { text: questionMatch[1], tag: null, options: [], glyphMarked: [], marked: -1, answer: [], problem: '' };
      continue;
    }
    const optionMatch = line.match(OPTION_LINE);
    if (optionMatch && current) {
      const state = current as OpenBlock;
      const body = optionMatch[1];
      // A trailing `=` marks the answer; one in the middle is part of the text.
      const isMarked = /=\s*$/u.test(body);
      const text = body.replace(/=\s*$/u, '');
      if (state.answer.length) blockProblem(state, 'an option arrived after the model answer');
      if (hasAnswerMark(text)) state.glyphMarked.push(state.options.length);
      state.options.push(stripAnswerMark(text));
      if (isMarked) state.marked = state.options.length - 1;
      continue;
    }
    // `=` at the start of a line is the essay's model answer. It cannot collide with an option
    // mark, which is always the last character of a `+` line, and no earlier reply contains one.
    const answerMatch = line.match(ANSWER_LINE);
    if (answerMatch && current) {
      const state = current as OpenBlock;
      if (state.options.length) blockProblem(state, 'a model answer arrived after options');
      state.answer.push(answerMatch[1]);
      continue;
    }
    if (!line.trim()) {
      flush();
      continue;
    }
    if (current) {
      const state = current as OpenBlock;
      // A stray line under a question continues whatever it follows: the model answer if one has
      // started, otherwise the last option, which is what a wrapped option looks like in a PDF
      // transcription, otherwise the stem.
      if (state.answer.length) state.answer.push(line);
      else if (state.options.length > 0) state.options[state.options.length - 1] += ` ${line}`;
      else state.text += ` ${line}`;
      continue;
    }
    ignoredLines += 1;
  }
  flush();
  return { questions, withoutMarkedAnswer, ignoredLines, essaysWithoutModelAnswer, byType, problems };
}
