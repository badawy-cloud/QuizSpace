import { deriveQuizTitle, isGenericQuizTitle, titleIsSupportedBySource } from './schemas';

/** One short line per section, in the document's own language. */
export type SectionSummary = string;

export interface TitleFallbackDeps {
  sourceFileName?: string | null;
  sourceText: string;
  sectionSummaries: SectionSummary[];
  /** The provider chain, injected so the fallback can be proven without a network call. */
  callModel: (prompt: string) => Promise<string>;
}

export interface TitleFallbackResult {
  title: string;
  /** True when the model named the quiz. The editor and the logs can say where the title came from. */
  fromModel: boolean;
}

/** The one small call, only ever made when the derived title is generic. */
export function buildTitlePrompt(summaries: SectionSummary[]): string {
  return [
    'Read these section summaries of one study document and name the subject they share.',
    'Answer with a title of three to six words, in the language of the summaries, with no quotes, no numbering and no punctuation at the end.',
    'Name the material itself, never the file.',
    '',
    ...summaries.filter(Boolean).map((summary, index) => `${index + 1}. ${summary}`),
  ].join('\n');
}

/**
 * The order is fixed: the deterministic subject from recurring words first, then one small call
 * over the section summaries when that subject is generic, then the plain material-naming title
 * that deriveQuizTitle already returns. The file name never becomes the title.
 */
export async function chooseTitleWithModelFallback(deps: TitleFallbackDeps): Promise<TitleFallbackResult> {
  const derived = deriveQuizTitle(deps.sourceFileName, deps.sourceText);
  if (!isGenericQuizTitle(derived)) {
    return { title: derived, fromModel: false };
  }

  const summaries = (deps.sectionSummaries || []).map(summary => String(summary || '').trim()).filter(Boolean);
  if (!summaries.length) {
    return { title: derived, fromModel: false };
  }

  try {
    const raw = await deps.callModel(buildTitlePrompt(summaries));
    const candidate = String(raw || '').trim().replace(/^["'«»\s]+|["'«»\s]+$/g, '').replace(/\s+/g, ' ');
    const support = `${summaries.join('\n')}\n${deps.sourceText || ''}`;
    if (candidate && !isGenericQuizTitle(candidate) && titleIsSupportedBySource(candidate, support)) {
      return { title: candidate, fromModel: true };
    }
  } catch {
    // The title call is a nicety. A provider that is down must never fail the whole extraction.
  }
  return { title: derived, fromModel: false };
}
