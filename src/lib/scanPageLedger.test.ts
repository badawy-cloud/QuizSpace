import { describe, expect, it, beforeEach } from 'vitest';
import { recordScanPage, recordedScanRows, resetScanLedger, scanPageTextAlreadyRead, scanPagesWithRows, scanRunKey } from './scanPageLedger';

const file = { name: 'p8.pdf', size: 100, lastModified: 7 };

describe('scan page ledger', () => {
  beforeEach(() => resetScanLedger(scanRunKey(file)));

  it('keys the run by name and size only, so a rebuilt file still matches', () => {
    const rebuilt = { name: 'p8.pdf', size: 100, lastModified: 999 };
    expect(scanRunKey(rebuilt)).toBe(scanRunKey(file));
  });

  it('keys the run by the file, so both loops ask about the same pages', () => {
    expect(scanRunKey(file)).toBe('p8.pdf:100');
    expect(scanRunKey(null)).toBe('');
  });

  it('remembers which pages produced rows and which produced none', () => {
    recordScanPage(scanRunKey(file), 0, [{ text: 'a' }, { text: 'b' }]);
    recordScanPage(scanRunKey(file), 1, []);
    expect([...scanPagesWithRows(scanRunKey(file))]).toEqual([0]);
  });

  it('hands the fallback the rows the primary already produced, in page order', () => {
    recordScanPage(scanRunKey(file), 1, [{ text: 'second page' }]);
    recordScanPage(scanRunKey(file), 0, [{ text: 'first page' }]);
    expect(recordedScanRows(scanRunKey(file)).map(row => row.text)).toEqual(['first page', 'second page']);
  });

  it('starts a new user action clean', () => {
    recordScanPage(scanRunKey(file), 0, [{ text: 'a' }]);
    resetScanLedger(scanRunKey(file));
    expect(recordedScanRows(scanRunKey(file))).toEqual([]);
    expect(scanPagesWithRows(scanRunKey(file)).size).toBe(0);
  });
});

describe('the fallback loop only reads the pages the primary did not produce', () => {
  it('skips a page that already produced rows and reads the one that did not', async () => {
    const runKey = scanRunKey(file);
    resetScanLedger(runKey);
    // The primary read page 0 and produced two rows, and failed before page 1.
    recordScanPage(runKey, 0, [{ text: 'q1' }, { text: 'q2' }]);
    const pages = ['page one', 'page two'];
    const read: number[] = [];
    const rows = recordedScanRows(runKey);
    for (let index = 0; index < pages.length; index += 1) {
      if (scanPagesWithRows(runKey).has(index)) continue;
      read.push(index);
      rows.push({ text: `fallback ${index}` });
    }
    expect(read).toEqual([1]);
    expect(rows.map(row => row.text)).toEqual(['q1', 'q2', 'fallback 1']);
  });
});

describe('a second OCR that splits the paper differently', () => {
  it('recognises p8\'s page by its text, not by its number', () => {
    const runKey = scanRunKey(file);
    resetScanLedger(runKey);
    recordScanPage(runKey, 0, [{ text: 'q' }], '١. اللبأ غني بشكل أساسي بأي مكون؟ ٢. أي من هذه الحيوانات مبيض مستحث؟ ٣. نقص أي فيتامين يسبب العشى الليلي؟');
    // The fallback's own OCR gives a slightly different transcription of the same page.
    expect(scanPageTextAlreadyRead(runKey, '١. اللبأ غني بشكل أساسي بأي مكون؟ ٢. أي من هذه الحيوانات مبيض مستحث؟')).toBe(true);
  });

  it('does not claim a page it has never seen', () => {
    const runKey = scanRunKey(file);
    resetScanLedger(runKey);
    recordScanPage(runKey, 0, [{ text: 'q' }], '١. اللبأ غني بشكل أساسي بأي مكون؟');
    expect(scanPageTextAlreadyRead(runKey, 'في قطيع من 240 بقرة أظهرت 15% شبقًا صامتًا')).toBe(false);
  });
});

describe('one ledger across the copies the bundler emits', () => {
  it('hands a second copy of this module the pages the first copy recorded', async () => {
    const runKey = scanRunKey(file);
    resetScanLedger(runKey);
    recordScanPage(runKey, 2, [{ text: 'q' }], '٢. أي من هذه الحيوانات مبيض مستحث؟');
    // The served build carried two copies of this module, one in the scan hook's chunk and one in
    // the creator's, and the fallback read the empty copy. A second instance stands in for it.
    const secondId = './scanPageLedger?copy=2';
    const second = (await import(/* @vite-ignore */ secondId)) as typeof import('./scanPageLedger');
    const first = await import('./scanPageLedger');
    // Same module, same namespace object; a second copy is a different one.
    expect(second).not.toBe(first);
    expect(second.scanPageRowCount(runKey, 2)).toBe(1);
    expect(second.recordedScanRows(runKey)).toHaveLength(1);
    expect(second.scanPageTextAlreadyRead(runKey, '٢. أي من هذه الحيوانات مبيض مستحث؟')).toBe(true);
  });

  it('keeps its state where every copy can reach it', () => {
    const runKey = 'held.pdf:9';
    resetScanLedger(runKey);
    recordScanPage(runKey, 1, [{ text: 'y' }]);
    const holder = (globalThis as any).__quizSpaceScanLedger_v1;
    expect(holder.runs.get(runKey).get(1)).toHaveLength(1);
  });
});
