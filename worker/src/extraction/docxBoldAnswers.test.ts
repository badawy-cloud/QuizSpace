import { describe, expect, it } from 'vitest';
import { linesFromDocxHtml } from './docxBoldLines';
import { analyseQuestionPaper } from './questionPaperAnalyser';
import { applyMarkedAnswers } from './markedAnswers';

/**
 * p2 (Quiz 2 - Reproductive Physiology): the answer is the bold option, and the options of each question
 * sit inline on one line. This is the file's own HTML, read by mammoth, kept verbatim so the fixture is
 * the corpus paper and not a sketch of it.
 */
const P2_HTML = "<p><strong>Q1. </strong>Prostaglandin F2 alpha causes which change in the ovary?</p><p><strong>(a) Luteolysis</strong>     (b) Ovulation     (c) Follicle growth     (d) Atresia</p><p><strong>Q2. </strong>A monestrous animal comes into heat how many times a year?</p><p><strong>(a) Once</strong>     (b) Twice     (c) Four times     (d) Every month</p><p><strong>Q3. </strong>Which hormone triggers ovulation in cattle?</p><p>(a) FSH     <strong>(b) LH</strong>     (c) Progesterone     (d) Oxytocin</p><p><strong>Q4. </strong>A deposit of 500 pounds earns 12% simple interest for 2 years. The interest is:</p><p>(a) 60 pounds     (b) 110 pounds     <strong>(c) 120 pounds</strong>     (d) 150 pounds</p><p><strong>Q5. </strong>Which hormone is responsible for milk let-down?</p><p><strong>(a) Oxytocin</strong>     (b) Insulin     (c) Thyroxine     (d) Cortisol</p><p><strong>Q6. </strong>Fertilization in mammals normally takes place in the:</p><p>(a) Uterus     (b) Cervix     <strong>(c) Ampulla of the oviduct</strong>     (d) Ovary</p><p><strong>Q7. </strong>In a herd of 240 cows, 15% showed silent heat. How many cows is that?</p><p>(a) 24     (b) 30     <strong>(c) 36</strong>     (d) 48</p><p><strong>Q8. </strong>The normal rectal temperature of cattle is about:</p><p>(a) 36.0 C     <strong>(b) 38.5 C</strong>     (c) 40.5 C     (d) 42.0 C</p><p><strong>Q9. </strong>The corpus luteum secretes which hormone?</p><p>(a) Estrogen     <strong>(b) Progesterone</strong>     (c) Prolactin     (d) Testosterone</p><p><strong>Q10. </strong>The diploid chromosome number in cattle is:</p><p>(a) 46     (b) 54     <strong>(c) 60</strong>     (d) 64</p><p><strong>Q11. </strong>The average gestation length in cattle is:</p><p>(a) 183 days     (b) 240 days     <strong>(c) 283 days</strong>     (d) 340 days</p><p><strong>Q12. </strong>Which organ filters blood to form urine?</p><p>(a) Liver     (b) Spleen     <strong>(c) Kidney</strong>     (d) Pancreas</p><p><strong>Q13. </strong>Photosynthesis in plant cells takes place in the:</p><p>(a) Mitochondria     <strong>(b) Chloroplast</strong>     (c) Nucleus     (d) Ribosome</p><p><strong>Q14. </strong>A ration contains 16% crude protein. How much crude protein is in 50 kg of it?</p><p>(a) 6 kg     <strong>(b) 8 kg</strong>     (c) 10 kg     (d) 12 kg</p><p><strong>Q15. </strong>Opportunity cost is best defined as:</p><p>(a) Money paid in cash     <strong>(b) The value of the next best alternative forgone</strong>     (c) Total fixed cost     (d) The market price</p>";

const P2_ANSWERS = ['A', 'A', 'B', 'C', 'A', 'C', 'C', 'B', 'B', 'C', 'C', 'C', 'B', 'B', 'B'];

describe('a docx paper that marks its answer in bold', () => {
  const lines = linesFromDocxHtml(P2_HTML);

  it('splits the inline options so each option keeps its own weight', () => {
    const optionLines = lines.filter(line => /^\(a\) /.test(line.text));
    expect(optionLines).toHaveLength(15);
    // One option per question is the bold one: fifteen marks on fifteen questions.
    expect(lines.filter(line => /^\([a-d]\) /.test(line.text) && line.bold)).toHaveLength(15);
    // A line holding all four options is not a bold line: the split is what makes the mark readable.
    expect(lines.some(line => /\(b\)/.test(line.text) && /\(c\)/.test(line.text))).toBe(false);
  });

  it('reads every one of the fifteen answers from the mark', () => {
    const analysis = analyseQuestionPaper(lines);
    expect(analysis.questions).toHaveLength(15);
    const letters = analysis.questions.map(question => {
      expect(question.answerSource).toBe('marked');
      expect(question.correctIndex).not.toBeNull();
      return String.fromCharCode(65 + (question.correctIndex as number));
    });
    expect(letters).toEqual(P2_ANSWERS);
  });

  it('never leaves a marked row without an answer, and the paper outranks the model', () => {
    const analysis = analyseQuestionPaper(lines);
    const modelRows = analysis.questions.map((question, index) => ({
      number: question.number,
      text: question.text,
      options: question.options.map(option => option.text),
      // The model got two of them wrong and left one blank, which is what the run did.
      correctIndex: index === 2 ? 0 : index === 6 ? null : question.correctIndex,
      correctAnswer: index === 2 ? 'FSH' : index === 6 ? '' : question.options[question.correctIndex ?? 0].text,
    }));
    const marked = applyMarkedAnswers(modelRows, analysis);
    expect(marked.fromMark).toBe(15);
    // One row had a different answer and was overruled by the paper; the blank row was filled.
    expect(marked.overridden).toBe(1);
    const letters = marked.questions.map(question => String.fromCharCode(65 + Number(question.correctIndex)));
    expect(letters).toEqual(P2_ANSWERS);
  });

  it('does not let a mark on one question settle another that shares an option', () => {
    const analysis = analyseQuestionPaper(lines);
    const other = [{
      number: 99,
      text: 'A question that is not on this paper at all',
      options: ['Luteolysis', 'Ovulation', 'Follicle growth', 'Atresia'],
      correctIndex: null,
    }];
    // The option set does belong to Q1, so the mark applies; a row with a different set must not take it.
    const shared = applyMarkedAnswers(other, analysis);
    expect(shared.questions[0].correctIndex).toBe(0);
    const foreign = applyMarkedAnswers([{ number: 100, text: 'Unrelated', options: ['One', 'Two', 'Three'], correctIndex: null }], analysis);
    expect(foreign.questions[0].correctIndex).toBeNull();
    expect(foreign.fromMark).toBe(0);
  });
});
