/** Arabic counting for question counts: 1 سؤال واحد، 2 سؤالان، 3-10 أسئلة، 11+ سؤالًا. */
export function arQuestionCount(n: number): string {
  const count = Math.max(0, Math.round(Number.isFinite(n) ? n : 0));
  if (count === 0) return 'لا أسئلة';
  if (count === 1) return 'سؤال واحد';
  if (count === 2) return 'سؤالان';
  if (count <= 10) return `${count} أسئلة`;
  return `${count} سؤالًا`;
}
