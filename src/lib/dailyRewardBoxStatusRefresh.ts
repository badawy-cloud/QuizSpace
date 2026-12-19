export function shouldScheduleDailyRewardBoxStatusRefresh(locked: boolean, nextAt: number | null): boolean {
  return locked && nextAt !== null;
}
