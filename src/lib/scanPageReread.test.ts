import { describe, expect, it } from 'vitest';
import { lettersIn, pageReadingProblem, paperReadsAsNumbered, readingLooksLikeDump, rereadUnreadablePages, stripPageMarkers } from './scanPageReread';

// The reading his own exported paper came back with for page 1: numbers, a check mark each, and
// fragments of the answer column. No stems, no options.
const CHECK_MARKS_ONLY = `--- صفحة 1 ---

**1.** ✓


**2.** ☑ 20 (d) 50 (b)


**3.** ☑


**4.** ☑


**5.** ☑ 1966 (i) 1948 (b)


**6.** ☑ %5 (b) %10 (z)


**7.** ☑ الإبدائية (d) الإعدادية (b) التانوية (z)`;

const READ_PAGE = `1 صدر الإعلان العالمي لحقوق الإنسان في عام:
(أ) 1948 (ب) 1945 (ج) 1954 (د) 1966
2 عدد مواد الإعلان العالمي لحقوق الإنسان:
(أ) 20 مادة (ب) 50 مادة (ج) 10 مواد (د) 30 مادة`;

describe('a page that was never really read', () => {
  it('sees the check marks page as no text at all', () => {
    expect(lettersIn(CHECK_MARKS_ONLY)).toBeLessThan(40);
    expect(pageReadingProblem(CHECK_MARKS_ONLY, true)).toBe('no-text');
  });

  it('accepts a page that carries numbered stems', () => {
    expect(pageReadingProblem(READ_PAGE, true)).toBeNull();
  });

  it('accepts an unnumbered page on a paper that is not numbered', () => {
    const essay = 'اشرح أثر الإعلان العالمي لحقوق الإنسان على الدساتير العربية الحديثة وما لحق ذلك من تعديلات تشريعية في قوانين العمل والتعليم والصحة.';
    expect(pageReadingProblem(essay, false)).toBeNull();
  });

  it('flags a long unnumbered page on a numbered paper', () => {
    const long = 'يتناول هذا الفصل التطور التاريخي للقانون الدولي لحقوق الإنسان منذ الإعلان العالمي مروراً بالعهدين الدوليين ثم الاتفاقيات المتخصصة التي عالجت منع التمييز والتعذيب وحقوق الطفل والمرأة وذوي الإعاقة، ويناقش أثر هذه الصكوك في الدساتير العربية الحديثة وما رافقها من تعديلات تشريعية في قوانين العمل والتعليم والصحة والضمان الاجتماعي، ثم يعرض لآليات الحماية الإقليمية والدولية ودور المنظمات غير الحكومية في الرقابة على الالتزامات، ويختم بمناقشة التحديات المعاصرة التي تفرضها الأزمات الاقتصادية والهجرة والنزاعات المسلحة على فاعلية هذه المنظومة وتطبيقها العملي في الدول النامية.';
    expect(pageReadingProblem(long, true)).toBe('no-numbered-stems');
  });

  it('flags a short unnumbered page on a numbered paper as too short', () => {
    const short = 'تتناول هذه الصفحة مقدمة عامة عن الحقوق والواجبات الأساسية للمواطن في الدستور دون أن تعرض أي أسئلة مرقّمة.';
    expect(pageReadingProblem(short, true)).toBe('too-short');
  });
});

describe('whether the paper reads as numbered', () => {
  it('is true when most pages carry numbered stems', () => {
    expect(paperReadsAsNumbered([READ_PAGE, READ_PAGE, 'صفحة بلا أرقام فيها كلام كثير'])).toBe(true);
  });

  it('is false for a paper of prose pages', () => {
    expect(paperReadsAsNumbered(['صفحة أولى فيها كلام', 'صفحة ثانية فيها كلام'])).toBe(false);
  });
});

describe('re-reading the pages that were not read', () => {
  it('replaces a check-marks page with the image reading and leaves good pages alone', async () => {
    const asked: number[] = [];
    const result = await rereadUnreadablePages({
      pages: [CHECK_MARKS_ONLY, READ_PAGE],
      pageNumbers: [1, 2],
      readPageAsImage: async pageNumber => {
        asked.push(pageNumber);
        return READ_PAGE;
      },
    });
    expect(asked).toEqual([1]);
    expect(result.reread).toEqual([1]);
    expect(result.unread).toEqual([]);
    expect(result.pages[0]).toBe(READ_PAGE);
    expect(result.pages[1]).toBe(READ_PAGE);
  });

  it('names a page that is still empty after the re-read and does not send it', async () => {
    const result = await rereadUnreadablePages({
      pages: [CHECK_MARKS_ONLY, READ_PAGE],
      pageNumbers: [1, 2],
      readPageAsImage: async () => '',
    });
    expect(result.unread).toEqual([1]);
    expect(result.pages[0]).toBe('');
    expect(result.pages[1]).toBe(READ_PAGE);
  });

  it('keeps the first reading when the re-read is worse', async () => {
    const sparse = 'يعرض هذا النص ملخصاً لمحاور الورقة التي تتناول الحقوق الاقتصادية والاجتماعية والثقافية في الدستور المصري، ثم ينتقل إلى مناقشة آليات الرقابة البرلمانية على تنفيذ الالتزامات الدستورية، ويشير إلى دور المحكمة الدستورية العليا في تفسير النصوص المتعلقة بالحق في التعليم والصحة والضمان الاجتماعي، ويختم بملاحظات حول التحديات التطبيقية التي تواجه تلك الحقوق في ظل القيود المالية والاقتصادية الراهنة.';
    const result = await rereadUnreadablePages({
      pages: [sparse, READ_PAGE, READ_PAGE],
      pageNumbers: [1, 2, 3],
      readPageAsImage: async () => 'كلمة واحدة',
    });
    expect(result.reread).toEqual([1]);
    expect(result.pages[0]).toBe(sparse);
  });
});

// The reading that produced 91 questions: a markdown outline of the word "okay", 6159 characters.
const DUMP = `--- صفحة 1 ---

**التحليل:**

*   **الصفحة:**

    *   **العنوان:** *حسناً*
    *   **المحتويات:**

        *   **قسم 16:**

            *   **النص:** *حسناً*

        *   **قسم 17:**

            *   **النص:** *حسناً*

        *   **قسم 18:**

            *   **النص:** *حسناً*

        *   **قسم 19:**

            *   **النص:** *حسناً*

        *   **قسم 20:**

            *   **النص:** *حسناً*

        *   **قسم 21:**

            *   **النص:** *حسناً*

        *   **قسم 22:**

            *   **النص:** *حسناً*

        *   **قسم 23:**

            *   **النص:** *حسناً*

        *   **قسم 24:**

            *   **النص:** *حسناً*

        *   **قسم 25:**

            *   **النص:** *حسناً*

        *   **قسم 26:**

            *   **النص:** *حسناً*

        *   **قسم 27:**

            *   **النص:** *حسناً*

        *   **قسم 28:**

            *   **النص:** *حسناً*`;

describe('a reading that is long but says one thing', () => {
  it('calls the outline dump a dump, whatever its length', () => {
    expect(readingLooksLikeDump(DUMP)).toBe(true);
    expect(pageReadingProblem(DUMP, false)).toBe('dump');
  });

  it('keeps a repetitive page that still numbers its questions', () => {
    // Page 1 of his paper: seven numbered stems, each followed by its answer line repeated.
    const repetitive = Array.from({ length: 7 }, (_, index) => `${index + 1} السؤال رقم ${index + 1} عن الحقوق:
(أ) خيار (ب) خيار (ج) خيار (د) خيار
الإجابة الصحيحة: (ب) خيار`).join('\n');
    expect(readingLooksLikeDump(repetitive)).toBe(true);
    expect(pageReadingProblem(repetitive, true)).toBeNull();
  });

  it('does not call a real page a dump', () => {
    expect(readingLooksLikeDump(READ_PAGE)).toBe(false);
  });

  it('does not call a short page a dump', () => {
    expect(readingLooksLikeDump('حسناً حسناً حسناً')).toBe(false);
  });

  it('treats a paper as numbered when any page numbers its questions', () => {
    expect(paperReadsAsNumbered([READ_PAGE, 'صفحة بلا أرقام', 'صفحة تانية بلا أرقام', 'صفحة تالتة بلا أرقام'])).toBe(true);
  });
});

describe('the image reader labels its own page', () => {
  it('keeps the words and drops the label, so the caller sends one marker', () => {
    const labelled = '--- صفحة 1 ---\nالدستور والتشريعات\n8 يُعرض المقبوض عليه على جهة التحقيق خلال:\nأ) 12 ساعة\n✓ ب) 24 ساعة';
    const result = { pages: [labelled] };
    expect(stripPageMarkers(labelled).startsWith('الدستور')).toBe(true);
    expect(/---\s*صفحة/.test(stripPageMarkers(labelled))).toBe(false);
  });

  it('re-reads a page and hands back a reading with no label in it', async () => {
    const result = await rereadUnreadablePages({
      pages: [CHECK_MARKS_ONLY],
      pageNumbers: [1],
      readPageAsImage: async () => '--- صفحة 1 ---\n' + READ_PAGE,
    });
    expect(result.pages[0]).toBe(READ_PAGE.trim());
  });
});

describe('a page that only reads one card at a time', () => {
  const CARDS_READ = '1 صدر الإعلان العالمي لحقوق الإنسان في عام:\nأ) 1948\nب) 1945\nج) 1954\nد) 1966\nالإجابة الصحيحة: (أ) 1948\n\n2 عدد مواد الإعلان العالمي:\nأ) 20 مادة\nب) 50 مادة\nج) 10 مادة\nد) 30 مادة\nالإجابة الصحيحة: (د) 30 مادة';

  it('reads the cards when the whole-page image pass left the page empty', async () => {
    const asked: number[] = [];
    const result = await rereadUnreadablePages({
      pages: [CHECK_MARKS_ONLY],
      pageNumbers: [1],
      readPageAsImage: async () => '--- صفحة 1 ---\n✓ ✓ ✓',
      readPageAsCards: async pageNumber => { asked.push(pageNumber); return CARDS_READ; },
      onCardRead: pageNumber => asked.push(pageNumber),
    });
    expect(asked).toContain(1);
    expect(result.unread).toEqual([]);
    expect(result.pages[0]).toContain('الإجابة الصحيحة');
  });

  it('still names the page when the cards give nothing either', async () => {
    const result = await rereadUnreadablePages({
      pages: [CHECK_MARKS_ONLY],
      pageNumbers: [1],
      readPageAsImage: async () => '✓ ✓ ✓',
      readPageAsCards: async () => '',
    });
    expect(result.unread).toEqual([1]);
    expect(result.pages[0]).toBe('');
  });

  it('never asks for cards when the page already reads', async () => {
    let asked = 0;
    const result = await rereadUnreadablePages({
      pages: [READ_PAGE],
      pageNumbers: [1],
      readPageAsImage: async () => READ_PAGE,
      readPageAsCards: async () => { asked += 1; return CARDS_READ; },
    });
    expect(asked).toBe(0);
    expect(result.unread).toEqual([]);
  });
});
