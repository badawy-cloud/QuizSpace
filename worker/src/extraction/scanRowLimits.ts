/**
 * Two ways a scanned run returns rows the paper does not have.
 *
 * A scan is read section by section, and each section's model numbers its own rows from one. The run
 * therefore arrives with more rows than the paper has questions, and with option lists that a bad read
 * turned into four copies of the same unit ("مليون/كجم" four times). Both are dropped here, and only
 * for a run without a text layer: a text-layer file is read from the document itself.
 */

const normalize = (value: unknown) => String(value ?? '').replace(/\s+/g, '').trim();

export interface OptionSanityResult<T> {
  rows: T[];
  droppedRepeatedOptions: number;
}

/**
 * A row whose options are not different answers is not a question anybody can answer: the reader sees
 * the same text four times, or has nothing to choose between.
 *
 * Numbers alone are enough to tell options apart, so a numeric question whose four options differ only
 * in their digits is kept: "35.8 ملجم/كجم" and "36.2 ملجم/كجم" are a real choice. What is dropped is the
 * row where the reading produced the same text again and again.
 */
export function dropFailedOptionRows<T extends Record<string, any>>(rows: T[]): OptionSanityResult<T> {
  const kept: T[] = [];
  let droppedRepeatedOptions = 0;
  for (const row of rows) {
    const options = Array.isArray(row?.options) ? row.options.map(normalize).filter(Boolean) : [];
    const distinct = new Set(options);
    if (options.length >= 2 && distinct.size < 2) {
      droppedRepeatedOptions += 1;
      continue;
    }
    kept.push(row);
  }
  return { rows: kept, droppedRepeatedOptions };
}

export interface NumberingCapResult<T> {
  rows: T[];
  droppedBeyondPaper: number;
  droppedRepeatedNumber: number;
  paperQuestions: number;
}

/**
 * Cap a run to the paper's own numbering.
 *
 * Sections renumber from one, so the same number appears several times in one run: the first row for a
 * number is kept and the later copies are dropped as repeats. Whatever is still left over the paper's
 * own question count is the model inventing past the end, and that is dropped too.
 */
export function capRowsToPaperNumbering<T extends Record<string, any>>(
  rows: T[],
  paperNumbers: Set<number>,
): NumberingCapResult<T> {
  if (paperNumbers.size < 5) {
    return { rows, droppedBeyondPaper: 0, droppedRepeatedNumber: 0, paperQuestions: paperNumbers.size };
  }
  const highest = Math.max(...paperNumbers);
  // The numbering is trusted only when it runs 1..highest with no hole. A paper whose numbering was
  // half-read (p5 numbers its questions in Roman numerals, so ten of fourteen were invisible here)
  // must never cost the run its last questions: the old cap truncated the rows to the count it had
  // read, which is a page silently going missing.
  let contiguous = true;
  for (let number = 1; number <= highest; number += 1) {
    if (!paperNumbers.has(number)) { contiguous = false; break; }
  }
  const seen = new Set<number>();
  const kept: T[] = [];
  let droppedRepeatedNumber = 0;
  let droppedBeyondPaper = 0;
  for (const row of rows) {
    const number = Number(row?.number);
    const hasNumber = Number.isInteger(number) && number >= 1;
    if (hasNumber && paperNumbers.has(number)) {
      if (seen.has(number)) { droppedRepeatedNumber += 1; continue; }
      seen.add(number);
      kept.push(row);
      continue;
    }
    if (hasNumber && contiguous && number > highest) {
      // Numbered past the paper's own last question: the model invented it.
      droppedBeyondPaper += 1;
      continue;
    }
    // No usable number, or a number from a paper whose numbering we could not read cleanly: kept. The
    // guards that read the text itself decide, not a count we are not sure of.
    kept.push(row);
  }
  return { rows: kept, droppedBeyondPaper, droppedRepeatedNumber, paperQuestions: paperNumbers.size };
}
