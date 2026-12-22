import { describe, expect, it } from 'vitest';
import { scanReadAccounting } from './scanReadAccounting';

describe('what a scan run may call unread', () => {
  it('counts a page that returned questions as read even when it sent no coverage', () => {
    const outcomes = [1, 2, 3, 4, 5, 6, 7].map(pageNumber => ({ pageNumber, rows: 7, hasCoverage: false }));
    const accounting = scanReadAccounting({ pageCount: 7, outcomes });
    expect(accounting.unread).toEqual([]);
    expect(accounting.sectionsProcessed).toBe(7);
    expect(accounting.sectionCount).toBe(7);
    expect(accounting.rowsWithoutCoverage).toBe(7);
  });

  it('names a page that returned nothing, and keeps the pages that did', () => {
    const accounting = scanReadAccounting({
      pageCount: 7,
      outcomes: [
        { pageNumber: 1, rows: 7, hasCoverage: true },
        { pageNumber: 2, rows: 0, hasCoverage: true },
        { pageNumber: 3, rows: 9, hasCoverage: true },
      ],
    });
    expect(accounting.unread).toEqual([2]);
    expect(accounting.sectionsProcessed).toBe(6);
    expect(accounting.rowsWithoutCoverage).toBe(0);
  });

  it('lets rows overrule a page the re-read had named unread', () => {
    // The shape that produced "0 of 7 parts read" beside a 48-question draft: the re-read names every
    // page unread, then the page loop sends all seven anyway and every one of them answers.
    const outcomes = [1, 2, 3, 4, 5, 6, 7].map(pageNumber => ({ pageNumber, rows: 7, hasCoverage: true }));
    const accounting = scanReadAccounting({ pageCount: 7, outcomes, unreadWithoutOutcome: [1, 2, 3, 4, 5, 6, 7] });
    expect(accounting.unread).toEqual([]);
    expect(accounting.sectionsProcessed).toBe(7);
  });

  it('keeps a page already known to be unread unread', () => {
    const accounting = scanReadAccounting({
      pageCount: 7,
      outcomes: [{ pageNumber: 1, rows: 5, hasCoverage: true }],
      unreadWithoutOutcome: [4],
    });
    expect(accounting.unread).toEqual([4]);
    expect(accounting.sectionsProcessed).toBe(6);
  });

  it('never reports more processed pages than the file holds', () => {
    const accounting = scanReadAccounting({
      pageCount: 2,
      outcomes: [
        { pageNumber: 1, rows: 3, hasCoverage: true },
        { pageNumber: 2, rows: 3, hasCoverage: true },
        { pageNumber: 3, rows: 3, hasCoverage: true },
      ],
    });
    expect(accounting.sectionCount).toBe(2);
    expect(accounting.sectionsProcessed).toBe(2);
  });

  it('reads nothing out of an empty file', () => {
    const accounting = scanReadAccounting({ pageCount: 0, outcomes: [] });
    expect(accounting).toEqual({ unread: [], sectionCount: 0, sectionsProcessed: 0, rowsWithoutCoverage: 0 });
  });
});
