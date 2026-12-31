/**
 * Source quality for Cosmo web search.
 *
 * Live 2026-12-31: a dollar-price answer claimed «بيانات رسمية من البنك
 * المركزي» and cited facebook.com/DollarTady. The citation did not support
 * the claim, and nothing in the pipeline said so: results reached the model
 * unranked and unlabelled, so a social-media page read like an authority.
 *
 * Here every result is classified by its host, ranked official-first, and
 * labelled in Arabic before the model ever sees it. Social media is dropped
 * whenever any non-social result exists; when it is all there is, it stays
 * but is labelled «مصدر غير رسمي» — never «رسمي» — and the synthesis
 * instruction tells the model to attribute only what the source supports.
 */

export interface SearchSource {
  title: string;
  url: string;
  snippet: string;
}

export type SourceTier = 'official' | 'reputable' | 'general' | 'social';

const TIER_RANK: Record<SourceTier, number> = { official: 0, reputable: 1, general: 2, social: 3 };

/** The honest Arabic label that travels with each source into the prompt and the reply. */
export const SOURCE_TIER_LABEL: Record<SourceTier, string> = {
  official: 'مصدر رسمي',
  reputable: 'مصدر إخباري موثوق',
  general: 'مصدر ويب عام، مش جهة رسمية',
  social: 'مصدر غير رسمي — سوشيال ميديا',
};

const SOCIAL_HOSTS = [
  'facebook.com', 'fb.com', 'fb.watch', 'x.com', 'twitter.com', 'instagram.com',
  'tiktok.com', 'youtube.com', 'youtu.be', 'threads.net', 'threads.com',
  'snapchat.com', 'reddit.com', 't.me', 'telegram.org', 'whatsapp.com',
  'linkedin.com', 'pinterest.com',
];

// Central banks and official bodies whose own domain is not a .gov one.
const OFFICIAL_HOSTS = [
  'cbe.org.eg', // Central Bank of Egypt
  'ecb.europa.eu', 'bankofengland.co.uk', 'bundesbank.de', 'boj.or.jp',
  'snb.ch', 'bankofcanada.ca', 'rba.gov.au', 'rbnz.govt.nz', 'sama.gov.sa',
  'centralbank.ae', 'cbk.gov.kw', 'qcb.gov.qa', 'cbb.gov.bh', 'cbj.gov.jo',
  'who.int', 'un.org', 'imf.org', 'worldbank.org', 'oecd.org', 'wto.org',
  'europa.eu', 'ncbi.nlm.nih.gov', 'pubmed.ncbi.nlm.nih.gov',
];

// Wire services, major newsrooms, journals, and banks: credible reporting,
// still not the issuing authority, so never labelled «رسمي».
const REPUTABLE_HOSTS = [
  'reuters.com', 'apnews.com', 'bbc.com', 'bbc.co.uk', 'bloomberg.com',
  'ft.com', 'wsj.com', 'economist.com', 'nytimes.com', 'theguardian.com',
  'aljazeera.net', 'aljazeera.com', 'skynewsarabia.com', 'alarabiya.net',
  'asharq.com', 'aawsat.com', 'independentarabia.com',
  'ahram.org.eg', 'gate.ahram.org.eg', 'almasryalyoum.com', 'youm7.com',
  'elwatannews.com', 'masrawy.com', 'cairo24.com', 'dostor.org',
  'nature.com', 'science.org', 'thelancet.com', 'nejm.org', 'bmj.com',
  'nbe.com.eg', 'banquemisr.com', 'cibeg.com', 'alexbank.com',
  'qnbalahli.com', 'hsbc.com', 'barclays.co.uk', 'jpmorganchase.com',
  'goldmansachs.com', 'bankrate.com',
];

function hostOf(url: string): string {
  try {
    return new URL(String(url || '')).hostname.toLowerCase().replace(/^www\./, '');
  } catch {
    return '';
  }
}

function hostMatches(host: string, domains: string[]): boolean {
  return domains.some(domain => host === domain || host.endsWith(`.${domain}`));
}

/** Classify one result by its host alone: who published it, not what it claims. */
export function classifySource(url: string): SourceTier {
  const host = hostOf(url);
  if (!host) return 'general';
  if (hostMatches(host, SOCIAL_HOSTS)) return 'social';
  // Government domains worldwide: .gov, .gov.eg, .gob.mx, .gouv.fr, .mil…
  if (/\.(?:gov|gob|gouv|mil)(?:\.[a-z]{2})?$/.test(host) || host.endsWith('.gov') || hostMatches(host, OFFICIAL_HOSTS)) {
    return 'official';
  }
  if (hostMatches(host, REPUTABLE_HOSTS)) return 'reputable';
  return 'general';
}

/**
 * Official first, then reputable, then general web; social media only when
 * nothing else came back at all. Order inside a tier is the provider's own
 * relevance order, kept stable.
 */
export function rankSearchResults<T extends SearchSource>(results: T[], limit = 5): T[] {
  const ranked = (Array.isArray(results) ? results : [])
    .map((result, index) => ({ result, index, tier: classifySource(result.url) }))
    .sort((a, b) => TIER_RANK[a.tier] - TIER_RANK[b.tier] || a.index - b.index);
  const nonSocial = ranked.filter(entry => entry.tier !== 'social');
  const kept = nonSocial.length ? nonSocial : ranked;
  return kept.slice(0, Math.max(0, limit)).map(entry => entry.result);
}

/**
 * What the synthesising model is told about citations. A number may only be
 * attributed to the body that actually published the cited page; a weak
 * source is named as weak in the answer, never dressed up as official.
 */
export const SEARCH_SYNTHESIS_INSTRUCTION = [
  'قواعد الاستشهاد بالمصادر دي (ملزمة):',
  '- كل مصدر مكتوب جنبه تصنيفه بين قوسين. انسب المعلومة لصاحب المصدر الفعلي بس: ما تقولش «رسمي» أو «بيانات البنك المركزي» أو «جهة رسمية» إلا لو المصدر اللي جبت منه المعلومة تصنيفه «مصدر رسمي» فعلًا.',
  '- لو المصدر «مصدر غير رسمي» أو «مصدر ويب عام»، قول كده صريح في الإجابة (مثال: «حسب صفحة غير رسمية على فيسبوك…») ونبّه إن الرقم مش مؤكد من جهة رسمية.',
  '- ما تنسبش للمصدر أكتر من اللي مكتوب في نصه فعلًا، ولو المصادر متعارضة أو ضعيفة قول ده بدل ما تختار رقم وتقدّمه كحقيقة مؤكدة.',
  '- حط رابط المصدر جنب المعلومة اللي جت منه.',
].join('\n');

/** The numbered, labelled source block the model answers from. */
export function formatSearchSourceBlock(results: SearchSource[], snippetChars = 600): string {
  const ranked = rankSearchResults(results);
  if (!ranked.length) return 'لا نتائج.';
  const block = ranked
    .map((result, index) => `[${index + 1}] ${result.title} (${SOURCE_TIER_LABEL[classifySource(result.url)]})\nURL: ${result.url}\n${String(result.snippet || '').slice(0, snippetChars)}`)
    .join('\n\n');
  return `${block}\n\n${SEARCH_SYNTHESIS_INSTRUCTION}`;
}

/**
 * Re-rank and label a source block the client already embedded in the
 * prompt («[1] title\nURL: …\nsnippet» entries), so the embedded path gets
 * the same ranking, social-media filtering, and honest labels as the tool
 * path. Returns null when the block holds no parseable entries, so the
 * caller keeps the original text rather than losing sources.
 */
export function annotateEmbeddedSourceBlock(block: string): { text: string; sources: SearchSource[] } | null {
  const entries = [...String(block || '').matchAll(/\[(\d+)\]\s*([^\n]+)\nURL:\s*(https?:\/\/\S+)(?:\n([\s\S]*?))?(?=\n\[\d+\]\s|\s*$)/g)]
    .map(match => ({
      // A title may already carry a tier label from a previous pass; strip it
      // so re-annotating never stacks labels.
      title: match[2].trim().replace(/\s*\((?:مصدر رسمي|مصدر إخباري موثوق|مصدر ويب عام[^)]*|مصدر غير رسمي[^)]*)\)\s*$/, ''),
      url: match[3].trim(),
      snippet: String(match[4] || '').replace(/\s+/g, ' ').trim(),
    }))
    .filter(entry => entry.url.length > 0);
  if (!entries.length) return null;
  const sources = rankSearchResults(entries);
  return { text: formatSearchSourceBlock(sources), sources };
}

const OFFICIAL_CLAIM = /(?:بيانات|أرقام|أسعار|سعر|تصريح|إعلان|مصدر|جهة|نشر[ةت]?)\s+(?:ال)?رسمي(?:ة)?|رسميًا|رسميا|وفق(?:ًا)?\s+(?:ل)?(?:بيانات\s+)?البنك\s+المركزي|حسب\s+(?:بيانات\s+)?البنك\s+المركزي|official\s+(?:central\s+bank\s+)?(?:data|figures|rate|source)/i;
const OFFICIAL_NEGATION = /(?:مش|غير|ليس|ليست|لا)\s+(?:\S+\s+){0,2}رسمي|مصدر\s+غير\s+رسمي|not\s+official|unofficial/i;

/**
 * Deterministic backstop behind the prompt: when no cited source is
 * official-tier but the answer still claims official/central-bank data, one
 * honest correction line is appended instead of letting the claim stand.
 * The answer itself is never rewritten.
 */
export function guardOfficialClaim(answer: string, sources: SearchSource[]): string {
  const text = String(answer || '');
  if (!text.trim() || !sources.length) return text;
  if (sources.some(source => classifySource(source.url) === 'official')) return text;
  if (!OFFICIAL_CLAIM.test(text) || OFFICIAL_NEGATION.test(text)) return text;
  return `${text}\n\nتنبيه: المصادر المتاحة في البحث ده مش رسمية، فالرقم اللي فوق مش مؤكد من جهة رسمية زي البنك المركزي.`;
}
