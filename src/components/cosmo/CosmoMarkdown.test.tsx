// @vitest-environment jsdom
import React from 'react';
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render } from '@testing-library/react';
import { FormattedText, renderInlineMd, safeCosmoHref, safeCosmoImageSrc } from './CosmoMarkdown';
import type { CosmoPalette } from './CosmoPalette';

afterEach(cleanup);

const THEME = {
  IS_DARK: true,
  FG: '#e2e8f0',
  MUTED: '#94a3b8',
  BORDER: '#2AC3BB40',
  BORDER_SOFT: '#ffffff14',
  CARD: '#0b1220',
} as unknown as CosmoPalette;

const inlineText = (line: string) => {
  const { container } = render(<div>{renderInlineMd(line, 'k', THEME)}</div>);
  return container.textContent || '';
};

const bubbleText = (text: string) => {
  const { container } = render(<FormattedText text={text} fg={THEME.FG} theme={THEME} />);
  return container.textContent || '';
};

const bubbleHtml = (text: string) => {
  const { container } = render(<FormattedText text={text} fg={THEME.FG} theme={THEME} />);
  return container.innerHTML;
};

describe('Cosmo markdown inline markers', () => {
  it('renders bold and leaves no asterisks', () => {
    expect(inlineText('**العنوان**: اختبار الأحياء')).toBe('العنوان: اختبار الأحياء');
    expect(inlineText('هذا **نص** عادي')).toBe('هذا نص عادي');
  });

  it('drops an unclosed bold marker instead of printing it', () => {
    expect(inlineText('**نص غير مغلق')).toBe('نص غير مغلق');
    expect(inlineText('انتهى هنا **')).toBe('انتهى هنا ');
  });

  it('keeps bold whose text contains an asterisk', () => {
    expect(inlineText('السعر **2*3** ريال')).toBe('السعر 2*3 ريال');
  });

  it('renders triple asterisks as bold text, with no stray marker', () => {
    expect(inlineText('***مهم***')).toBe('مهم');
    expect(inlineText('هذا ***مهم*** جدًا')).toBe('هذا مهم جدًا');
  });

  it('keeps italic and code working', () => {
    expect(inlineText('هذا *مائل* هنا')).toBe('هذا مائل هنا');
    expect(inlineText('شغّل `npm test` الآن')).toBe('شغّل npm test الآن');
  });
});

describe('Cosmo markdown bubbles', () => {
  it('renders bold that wraps across a newline as bold, not as literal asterisks', () => {
    const text = '**العنوان الطويل الذي ينكسر\nعلى سطرين في الشاشة** ثم بقية الكلام';
    expect(bubbleText(text)).not.toContain('**');
    expect(bubbleHtml(text)).toContain('<strong');
    expect(bubbleText(text)).toContain('العنوان الطويل الذي ينكسر على سطرين في الشاشة');
  });

  it('does not merge a structural line into an open bold span', () => {
    const text = '**ملاحظة\n- **الأرض**: عشب\n- **السماء**: زرقاء';
    const rendered = bubbleText(text);
    expect(rendered).not.toContain('**');
    expect(bubbleHtml(text)).toContain('<strong');
  });

  it('shows no asterisks for the shapes a model actually writes', () => {
    const reply = [
      'الصورة دي لقطة شاشة لاختبار أحياء:',
      '',
      '- **العنوان**: اختبار الأحياء - الفصل الثالث',
      '- **السؤال**: أي مما يلي يمثل وحدة بناء',
      'الجسم في الكائنات الحية؟',
      '- **الإجابة**: ب. الخلية',
      '',
      '***ملاحظة***: النص اللي فوق مقروء بالكامل.',
      'وسعر النسخة **2*3** جنيه لو حبيت.',
    ].join('\n');
    const rendered = bubbleText(reply);
    expect(rendered).not.toContain('**');
    expect(rendered).not.toContain('***');
    expect(bubbleHtml(reply)).toContain('<strong');
    expect(rendered).toContain('الإجابة: ب. الخلية');
  });
});

describe('Cosmo reply formatting the bubble renders', () => {
  it('renders ==نص== as coloured text, not literal equals signs', () => {
    const { container } = render(<FormattedText text={'النتيجة هي ==الخلية== في كل الحالات.'} fg={THEME.FG} theme={THEME} />);
    expect(container.textContent).toBe('النتيجة هي الخلية في كل الحالات.');
    const hl = container.querySelector('span[style*="rgb(42, 195, 187)"]');
    expect(hl, 'the highlighted phrase carries the accent colour').toBeTruthy();
    expect(hl?.textContent).toBe('الخلية');
  });

  it('renders a pipe table as a real table with a header row', () => {
    const reply = ['| النوع | العدد |', '|---|---|', '| اختيار من متعدد | 23 |', '| مقالي | 0 |'].join('\n');
    const { container } = render(<FormattedText text={reply} fg={THEME.FG} theme={THEME} />);
    expect(container.querySelectorAll('table').length).toBe(1);
    expect(container.querySelectorAll('th').length).toBe(2);
    expect(container.querySelectorAll('tbody tr').length).toBe(2);
    expect(container.textContent).not.toContain('|---|');
  });

  it('keeps a table readable when a cell carries bold and colour', () => {
    const reply = ['| البند | القيمة |', '|---|---|', '| **النتيجة** | ==ناجح== |'].join('\n');
    const { container } = render(<FormattedText text={reply} fg={THEME.FG} theme={THEME} />);
    expect(container.querySelectorAll('table').length).toBe(1);
    expect(container.querySelector('td strong')?.textContent).toBe('النتيجة');
    expect(container.textContent).not.toContain('==');
  });
});

describe('Cosmo markdown links stay copyable and safe', () => {
  it('linkifies a bare URL as plain selectable text, punctuation outside', () => {
    const { container } = render(
      <FormattedText text={'المصدر: https://example.com/lesson.'} fg={THEME.FG} theme={THEME} />,
    );
    const link = container.querySelector('a');
    expect(link?.getAttribute('href')).toBe('https://example.com/lesson');
    expect(link?.textContent).toBe('https://example.com/lesson');
    expect(container.textContent).toContain('https://example.com/lesson.');
    expect(link?.className).toContain('select-text');
  });

  it('never renders a javascript: href as a live link', () => {
    const { container } = render(
      <FormattedText text={'[اضغط هنا](javascript:alert(1))'} fg={THEME.FG} theme={THEME} />,
    );
    expect(container.querySelector('a')).toBeNull();
    expect(container.textContent).toContain('اضغط هنا');
    expect(safeCosmoHref('javascript:alert(1)')).toBeNull();
    expect(safeCosmoHref('data:text/html,x')).toBeNull();
    expect(safeCosmoHref('/explore')).toBe('/explore');
    expect(safeCosmoHref('https://example.com')).toBe('https://example.com');
  });

  it('renders blockquotes and rules instead of printing their markers', () => {
    const { container } = render(
      <FormattedText text={'> تعريف: الخلية وحدة البناء\n\n---\n\nالخلاصة'} fg={THEME.FG} theme={THEME} />,
    );
    expect(container.querySelector('blockquote')?.textContent).toContain('تعريف: الخلية');
    expect(container.querySelector('hr')).not.toBeNull();
    expect(container.textContent).not.toContain('---');
  });
});

describe('an audio link in a reply', () => {
  const audioUrl = 'https://quiz-space-audio.yo01009950871.workers.dev/cell-sample.mp3';

  it('renders a player and keeps the URL out of the text', () => {
    const { container } = render(<FormattedText text={`اسمع ده:\n${audioUrl}\nوبعدين قولي رأيك.`} fg={THEME.FG} theme={THEME} />);
    expect(container.querySelector('audio')).not.toBeNull();
    expect(container.querySelector('input[type="range"]')).not.toBeNull();
    expect(container.textContent || '').not.toContain('cell-sample.mp3');
    // The words around it stay.
    expect(container.textContent || '').toContain('اسمع ده');
    expect(container.textContent || '').toContain('وبعدين قولي رأيك');
  });

  it('takes trailing sentence punctuation out of the link', () => {
    const { container } = render(<FormattedText text={`الملف: ${audioUrl}.`} fg={THEME.FG} theme={THEME} />);
    const audio = container.querySelector('audio');
    expect(audio?.getAttribute('src')).toBe(audioUrl);
  });

  it('gives every sound file its own player, in order', () => {
    const second = 'https://quiz-space-audio.yo01009950871.workers.dev/second.ogg';
    const { container } = render(<FormattedText text={`${audioUrl}\n${second}`} fg={THEME.FG} theme={THEME} />);
    const sources = Array.from(container.querySelectorAll('audio')).map(a => a.getAttribute('src'));
    expect(sources).toEqual([audioUrl, second]);
  });

  it('leaves a normal link as a link', () => {
    const { container } = render(<FormattedText text="شوف https://www.quiz-space.live/help" fg={THEME.FG} theme={THEME} />);
    expect(container.querySelector('audio')).toBeNull();
    expect(container.querySelector('a')?.getAttribute('href')).toContain('quiz-space.live/help');
  });
});

describe('a PDF link and the daily limit in a reply', () => {
  it('renders a PDF card with open/download and hides the raw link', () => {
    const url = 'https://quiz-space.live/files/cell-summary.pdf?sig=secret';
    const { container } = render(<FormattedText text={`الملخص جاهز:\n${url}`} fg={THEME.FG} theme={THEME} />);
    const card = container.querySelector('[data-testid="cosmo-pdf-card"]');
    expect(card).not.toBeNull();
    expect(card?.textContent).toContain('cell summary');
    expect(container.textContent || '').not.toContain('sig=secret');
    expect(container.textContent || '').not.toContain(url);
    // Open/download are buttons acting through blob URLs: no anchor carries the signed link.
    expect(card?.querySelectorAll('a')).toHaveLength(0);
    const buttons = Array.from(card?.querySelectorAll('button') || []);
    expect(buttons.map(b => b.textContent?.trim())).toEqual(['فتح', 'تنزيل']);
    expect(container.innerHTML).not.toContain('sig=secret');
  });

  it('uses the markdown label as the PDF title', () => {
    const { container } = render(<FormattedText text={'[ملخص الخلية](https://quiz-space.live/f/x.pdf)'} fg={THEME.FG} theme={THEME} />);
    expect(container.querySelector('[data-testid="cosmo-pdf-card"]')?.textContent).toContain('ملخص الخلية');
  });

  it('renders the daily-limit state with renewal hours from the message', () => {
    const { container } = render(<FormattedText text={'وصلت للحد اليومي لطلبات كوزمو (120 طلب في اليوم). بيتجدد بعد 5 ساعات.'} fg={THEME.FG} theme={THEME} />);
    const card = container.querySelector('[data-testid="cosmo-daily-limit"]');
    expect(card?.textContent).toContain('120 طلب في اليوم');
    expect(card?.textContent).toContain('بيتجدد بعد 5 ساعات');
  });

  it('computes renewal hours to midnight when the message omits them', async () => {
    const { hoursUntilMidnight, parseDailyLimit } = await import('./CosmoReplyCards');
    expect(parseDailyLimit('وصلت للحد اليومي (١٢٠ طلب في اليوم)')).toEqual({ limit: 120, renewalHours: undefined });
    expect(hoursUntilMidnight(new Date(2026, 11, 27, 20, 30))).toBe(4);
    const { container } = render(<FormattedText text={'وصلت للحد اليومي لطلبات كوزمو (120 طلب في اليوم).'} fg={THEME.FG} theme={THEME} />);
    expect(container.querySelector('[data-testid="cosmo-daily-limit"]')?.textContent).toMatch(/بيتجدد بعد/);
  });
});

describe('a markdown image in a reply', () => {
  it('renders a small square image in place instead of a link', () => {
    const { container } = render(
      <FormattedText text={'دي الخلية:\n![رسم الخلية](https://quiz-space.live/img/cell.png?sig=1)\nلاحظ النواة.'} fg={THEME.FG} theme={THEME} />,
    );
    const img = container.querySelector('img');
    expect(img?.getAttribute('src')).toBe('https://quiz-space.live/img/cell.png?sig=1');
    expect(img?.getAttribute('alt')).toBe('رسم الخلية');
    expect(img?.className).toContain('aspect-square');
    expect(img?.className).toContain('w-40');
    expect(container.querySelector('a')).toBeNull();
    expect(container.textContent).not.toContain('![');
    expect(container.textContent).toContain('لاحظ النواة.');
  });

  it('keeps an unsafe or non-image destination as a link or label, never an image', () => {
    const page = render(<FormattedText text={'![الدرس](https://quiz-space.live/lesson)'} fg={THEME.FG} theme={THEME} />);
    expect(page.container.querySelector('img')).toBeNull();
    expect(page.container.querySelector('a')?.getAttribute('href')).toBe('https://quiz-space.live/lesson');
    expect(page.container.querySelector('a')?.textContent).toBe('الدرس');

    const script = render(<FormattedText text={'![اضغط](javascript:alert(1))'} fg={THEME.FG} theme={THEME} />);
    expect(script.container.querySelector('img')).toBeNull();
    expect(script.container.querySelector('a')).toBeNull();
    expect(script.container.textContent).toContain('اضغط');

    expect(safeCosmoImageSrc('http://example.com/cell.png')).toBeNull();
    expect(safeCosmoImageSrc('data:image/png;base64,x')).toBeNull();
    expect(safeCosmoImageSrc('https://example.com/cell.svg')).toBeNull();
    expect(safeCosmoImageSrc('/img/cell.webp')).toBe('/img/cell.webp');
  });
});
