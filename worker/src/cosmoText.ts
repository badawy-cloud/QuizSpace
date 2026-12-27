/**
 * No emoji in what the app says to a member.
 *
 * His rule since 9 Dec: no emoji anywhere in the interface, after one rendered as an empty box on his
 * own phone. A model's reply is interface text, and a model writes emoji without being asked - the
 * first handed-off Cosmo quiz ended its sentence with a rocket. A prompt rule is advice; this is the
 * rule, applied to the text before it leaves the worker.
 *
 * Only the reply text is cleaned. Anything a tool writes - a file's contents, a quiz question, a
 * document - is not touched here.
 */

const EMOJI = /[\u{1F000}-\u{1FAFF}\u{2190}-\u{21FF}\u{2300}-\u{23FF}\u{2460}-\u{24FF}\u{25A0}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}\u{20E3}]/gu;

export function stripEmoji(text: string): string {
  if (!text || !EMOJI.test(text)) return text;
  EMOJI.lastIndex = 0;
  const cleaned = text
    .replace(EMOJI, '')
    // Removing a symbol can leave a double space or a space before the punctuation that followed it.
    .replace(/[ \t]{2,}/g, ' ')
    .replace(/[ \t]+([،.,!؟:;])/g, '$1')
    .replace(/[ \t]+$/gm, '');
  return cleaned.trim();
}
