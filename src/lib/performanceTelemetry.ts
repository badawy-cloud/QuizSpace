import { recordWebVital } from './db';

export type WebVitalName = 'lcp' | 'fcp' | 'cls' | 'ttfb';

export function getDeviceClass(viewportWidth: number): 'mobile' | 'tablet' | 'desktop' {
  if (viewportWidth < 640) return 'mobile';
  if (viewportWidth < 1024) return 'tablet';
  return 'desktop';
}

export function canReportWebVital(metric: WebVitalName, value: number): boolean {
  return Number.isFinite(value) && value >= 0 && value <= 600000 && ['lcp', 'fcp', 'cls', 'ttfb'].includes(metric);
}

export function startWebVitalsReporting(): void {
  if (typeof window === 'undefined' || typeof performance === 'undefined') return;
  const sessionKey = `quizspace:web-vitals:${window.location.pathname}`;
  if (window.sessionStorage.getItem(sessionKey)) return;
  window.sessionStorage.setItem(sessionKey, 'reported');

  const path = window.location.pathname.slice(0, 200) || '/';
  const deviceClass = getDeviceClass(window.innerWidth);
  const reported = new Set<WebVitalName>();
  /**
   * The metrics are observed immediately, but nothing is sent until the page is loaded
   * and idle. Sending at boot put three record_web_vital calls in the same window as the
   * profile and the feed, where they queued behind them and cost 7 seconds each; nothing
   * on screen waits for telemetry, so it goes last.
   */
  const pending: Array<{ metric: WebVitalName; value: number }> = [];
  let flushScheduled = false;
  const flush = () => {
    flushScheduled = false;
    pending.splice(0).forEach(({ metric, value }) => {
      void recordWebVital(metric, Number(value.toFixed(3)), path, deviceClass).catch(() => undefined);
    });
  };
  const scheduleFlush = () => {
    if (flushScheduled) return;
    flushScheduled = true;
    const send = () => {
      const idle = (window as unknown as { requestIdleCallback?: (cb: () => void, opts?: { timeout: number }) => void }).requestIdleCallback;
      if (typeof idle === 'function') idle(flush, { timeout: 4000 });
      else window.setTimeout(flush, 2000);
    };
    if (document.readyState === 'complete') {
      send();
      return;
    }
    window.addEventListener('load', send, { once: true });
    // A page that never finishes loading must not lose its vitals: on a slow backend the
    // document can sit in 'interactive' for a minute. By then the boot burst is long over,
    // so sending here is still off the critical path.
    window.setTimeout(send, 12000);
  };
  const report = (metric: WebVitalName, value: number) => {
    if (reported.has(metric) || !canReportWebVital(metric, value)) return;
    reported.add(metric);
    pending.push({ metric, value });
    scheduleFlush();
  };

  const navigation = performance.getEntriesByType('navigation')[0] as PerformanceNavigationTiming | undefined;
  if (navigation) report('ttfb', navigation.responseStart - navigation.requestStart);

  if ('PerformanceObserver' in window) {
    try {
      const paintObserver = new PerformanceObserver((list) => {
        list.getEntries().forEach((entry) => {
          if (entry.name === 'first-contentful-paint') report('fcp', entry.startTime);
        });
      });
      paintObserver.observe({ type: 'paint', buffered: true });
    } catch { /* Paint observation is unavailable in some browsers. */ }

    try {
      const lcpObserver = new PerformanceObserver((list) => {
        const entries = list.getEntries();
        const entry = entries[entries.length - 1] as PerformanceEntry | undefined;
        if (entry) report('lcp', entry.startTime);
      });
      lcpObserver.observe({ type: 'largest-contentful-paint', buffered: true });
    } catch { /* LCP observation is unavailable in some browsers. */ }

    try {
      let cumulativeShift = 0;
      const layoutObserver = new PerformanceObserver((list) => {
        list.getEntries().forEach((entry: any) => {
          if (!entry.hadRecentInput) cumulativeShift += Number(entry.value || 0);
        });
      });
      layoutObserver.observe({ type: 'layout-shift', buffered: true });
      window.addEventListener('pagehide', () => report('cls', cumulativeShift), { once: true });
    } catch { /* CLS observation is unavailable in some browsers. */ }
  }
}
