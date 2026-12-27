/**
 * TEMPORARY DIAGNOSTIC - remove before launch, with the other SCAN-* lines.
 *
 * One named row, followed end to end. Fifty rows logged at one point tells you nothing about which
 * pass moved an answer; two rows followed through every point name the line that did it.
 */
const MARKERS = ['صدر الإعلان العالمي', 'اعتمدت الجمعية العامة'];

export function traceRows(point: string, rows: unknown, extra?: Record<string, unknown>): void {
  try {
    const list = Array.isArray(rows) ? rows : [];
    const picked = list
      .map((row: any) => ({ row, marker: MARKERS.find(marker => String(row?.text ?? row?.stem ?? '').includes(marker)) }))
      .filter(entry => entry.marker)
      .map(({ row, marker }) => ({
        which: marker === MARKERS[0] ? 'Q1' : 'Q5',
        number: row?.number ?? row?.badgeNumber ?? null,
        correctIndex: row?.correctIndex ?? row?.correct ?? null,
        correctAnswer: String(row?.correctAnswer ?? '').slice(0, 40),
        options: Array.isArray(row?.options)
          ? row.options.map((option: any) => String(typeof option === 'string' ? option : option?.text ?? '').slice(0, 18))
          : [],
      }));
    if (!picked.length) return;
    console.info('SCAN-ROW-TRACE', JSON.stringify({ point, rows: list.length, ...(extra || {}), picked }));
  } catch {
    /* a diagnostic must never break the page */
  }
}
