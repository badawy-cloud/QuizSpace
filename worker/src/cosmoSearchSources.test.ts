import { describe, expect, it } from 'vitest';
import {
  SEARCH_SYNTHESIS_INSTRUCTION,
  annotateEmbeddedSourceBlock,
  classifySource,
  formatSearchSourceBlock,
  guardOfficialClaim,
  rankSearchResults,
} from './cosmoSearchSources';

const facebook = { title: 'الدولار توداي', url: 'https://www.facebook.com/DollarTady', snippet: 'الدولار 53.84 شراء و53.98 بيع' };
const centralBank = { title: 'أسعار الصرف', url: 'https://www.cbe.org.eg/ar/economic-research/statistics/exchange-rates', snippet: 'الدولار 53.50' };
const reuters = { title: 'Egypt pound', url: 'https://www.reuters.com/markets/currencies/', snippet: 'pound steady' };
const blog = { title: 'سعر الدولار', url: 'https://some-blog.example/usd', snippet: 'الدولار 54' };

describe('Cosmo search source quality', () => {
  it('classifies hosts: official, reputable, general, social', () => {
    expect(classifySource('https://www.cbe.org.eg/x')).toBe('official');
    expect(classifySource('https://www.federalreserve.gov/x')).toBe('official');
    expect(classifySource('https://mohp.gov.eg/x')).toBe('official');
    expect(classifySource('https://www.reuters.com/x')).toBe('reputable');
    expect(classifySource('https://www.nbe.com.eg/x')).toBe('reputable');
    expect(classifySource('https://some-blog.example/x')).toBe('general');
    expect(classifySource('https://www.facebook.com/DollarTady')).toBe('social');
    expect(classifySource('https://x.com/someone/status/1')).toBe('social');
    expect(classifySource('https://www.instagram.com/p/1')).toBe('social');
    expect(classifySource('https://www.tiktok.com/@a/video/1')).toBe('social');
    expect(classifySource('not a url')).toBe('general');
  });

  it('ranks official first and drops social media when anything else exists', () => {
    const ranked = rankSearchResults([facebook, blog, reuters, centralBank]);
    expect(ranked.map(r => r.url)).toEqual([centralBank.url, reuters.url, blog.url]);
  });

  it('keeps social media only when it is all there is, labelled unofficial', () => {
    const ranked = rankSearchResults([facebook]);
    expect(ranked).toEqual([facebook]);
    const block = formatSearchSourceBlock([facebook]);
    expect(block).toContain('(مصدر غير رسمي — سوشيال ميديا)');
    expect(block).not.toContain('(مصدر رسمي)');
  });

  it('labels every source in the block and carries the citation rules', () => {
    const block = formatSearchSourceBlock([facebook, centralBank, reuters]);
    expect(block).toContain('[1] أسعار الصرف (مصدر رسمي)');
    expect(block).toContain('(مصدر إخباري موثوق)');
    expect(block).not.toContain('facebook.com');
    expect(block).toContain(SEARCH_SYNTHESIS_INSTRUCTION);
    expect(SEARCH_SYNTHESIS_INSTRUCTION).toContain('مصدر غير رسمي');
    expect(formatSearchSourceBlock([])).toBe('لا نتائج.');
  });

  it('re-ranks and labels a client-embedded source block', () => {
    const embedded = [
      'نتائج البحث الحديثة:',
      `[1] ${facebook.title}\nURL: ${facebook.url}\n${facebook.snippet}`,
      `[2] ${centralBank.title}\nURL: ${centralBank.url}\n${centralBank.snippet}`,
    ].join('\n\n');
    const annotated = annotateEmbeddedSourceBlock(embedded);
    expect(annotated?.sources.map(s => s.url)).toEqual([centralBank.url]);
    expect(annotated?.text).toContain('(مصدر رسمي)');
    expect(annotated?.text).not.toContain('facebook.com');
    expect(annotateEmbeddedSourceBlock('لا مصادر هنا')).toBeNull();
  });

  it('corrects an official-data claim that no official source supports', () => {
    const claim = 'سعر الدولار 53.84 شراء و53.98 بيع حسب بيانات رسمية من البنك المركزي.';
    const guarded = guardOfficialClaim(claim, [facebook]);
    expect(guarded).toContain('المصادر المتاحة في البحث ده مش رسمية');
    // An official source in the set: the claim may stand.
    expect(guardOfficialClaim(claim, [centralBank, facebook])).toBe(claim);
    // An already-honest answer is left alone.
    const honest = 'حسب صفحة غير رسمية على فيسبوك، الدولار 53.84، والرقم مش رسمي.';
    expect(guardOfficialClaim(honest, [facebook])).toBe(honest);
    // No official claim, no correction.
    expect(guardOfficialClaim('الدولار 53.84 حسب المصدر اللي فوق.', [facebook]))
      .toBe('الدولار 53.84 حسب المصدر اللي فوق.');
  });
});
