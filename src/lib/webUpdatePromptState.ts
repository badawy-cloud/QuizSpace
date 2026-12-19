const SKIPPED_KEY = 'quizspace-web-update-dismissed-build';
const FALLBACK_MS = 5000;
let skippedInTab: string | null = null;

export function rememberSkippedWebBuild(build: string): void {
  skippedInTab = build;
  try { window.localStorage.setItem(SKIPPED_KEY, build); } catch { /* Keep the dismissal in this tab. */ }
}

export function visibleWebUpdate(running: string, deployed: string): string | null {
  if (running === 'dev' || running === deployed) return null;
  let skipped = skippedInTab;
  try { skipped = window.localStorage.getItem(SKIPPED_KEY) ?? skipped; } catch { /* Storage is optional. */ }
  return deployed === skipped ? null : deployed;
}

export function createAcceptedWebUpdate(reload: () => void) {
  let accepted = false;
  let finished = false;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const cancelTimer = () => {
    if (timer === undefined) return;
    clearTimeout(timer);
    timer = undefined;
  };
  const finish = () => {
    if (!accepted || finished) return;
    finished = true;
    cancelTimer();
    reload();
  };
  return {
    begin() {
      if (accepted) return false;
      accepted = true;
      return true;
    },
    armFallback() {
      if (!accepted || finished || timer !== undefined) return;
      timer = setTimeout(finish, FALLBACK_MS);
    },
    controllerChanged: finish,
    finish,
    cancelTimer,
  };
}
