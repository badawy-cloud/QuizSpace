/**
 * True/false statements that print their own answer underneath: "The mare is a seasonal polyestrous
 * animal with long-day breeding." / "Answer: True".
 *
 * p6 prints six of them above its short-answer section. The model reads them fine, but on a page whose
 * questions are headings there is no model call at all - the headings are read from the page - so
 * without this the six statements were lost while the eight essays arrived. Half a paper is not a
 * reading.
 */

export interface LabeledStatement {
  text: string;
  type: 'tf';
  options: string[];
  correctIndex: number;
  correctAnswer: string;
  answerSource: 'label';
  reviewRequired: false;
  generatedBy: string;
}

const ANSWER_LINE = /^\s*(?:answer|الإجابة|الاجابة|الجواب)\s*[:：]\s*(true|false|صح|صحيح|خطأ|خطا|خاطئ)\s*\.?\s*$/iu;
const TRUE_WORDS = /^(true|صح|صحيح)$/iu;

export function findLabeledStatements(lines: Array<{ text?: unknown }>): LabeledStatement[] {
  const rows = (Array.isArray(lines) ? lines : []).map(line => String(line?.text ?? '').trim());
  const statements: LabeledStatement[] = [];
  for (let index = 0; index < rows.length - 1; index += 1) {
    const statement = rows[index];
    if (!statement || statement.length < 12) continue;
    // The statement is the line the answer belongs to; a heading or a section label is not a statement.
    if (/^(section|part|unit|chapter)\b/iu.test(statement)) continue;
    if (/^answer\s*[:：]/iu.test(statement)) continue;
    const answer = ANSWER_LINE.exec(rows[index + 1]);
    if (!answer) continue;
    const isTrue = TRUE_WORDS.test(answer[1]);
    const arabic = /[\u0600-\u06FF]/.test(statement);
    const options = arabic ? ['صح', 'خطأ'] : ['True', 'False'];
    statements.push({
      text: statement,
      type: 'tf',
      options,
      correctIndex: isTrue ? 0 : 1,
      correctAnswer: options[isTrue ? 0 : 1],
      answerSource: 'label',
      reviewRequired: false,
      generatedBy: 'statements/labeled',
    });
  }
  return statements;
}
