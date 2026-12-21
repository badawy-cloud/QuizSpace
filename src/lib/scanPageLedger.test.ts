import { describe, expect, it, beforeEach } from 'vitest';
import { recordScanPage, recordedScanRows, resetScanLedger, scanPagesWithRows, scanRunKey } from './scanPageLedger';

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
