import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { canReportWebVital, getDeviceClass } from './performanceTelemetry';

describe('performance telemetry helpers', () => {
  it('classifies device sizes without collecting a user agent fingerprint', () => {
    expect(getDeviceClass(390)).toBe('mobile');
    expect(getDeviceClass(768)).toBe('tablet');
    expect(getDeviceClass(1280)).toBe('desktop');
  });

  it('accepts bounded metric values only', () => {
    expect(canReportWebVital('lcp', 1250.5)).toBe(true);
    expect(canReportWebVital('cls', -0.01)).toBe(false);
    expect(canReportWebVital('fcp', 700000)).toBe(false);
  });
});

describe('web vitals are sent after the page is idle, not at boot', () => {
  it('never calls the RPC from the boot path', () => {
    const source = readFileSync(new URL('./performanceTelemetry.ts', import.meta.url), 'utf8');
    // The metrics are observed immediately but queued, and the queue only flushes after load.
    expect(source).toContain('pending.push({ metric, value })');
    expect(source).toContain('requestIdleCallback');
    expect(source).toContain("window.addEventListener('load', send, { once: true })");
    // A page stuck in 'interactive' still reports, after the burst has cleared.
    expect(source).toContain('window.setTimeout(send, 12000)');
    // No direct send inside report().
    expect(source).not.toMatch(/reported\.add\(metric\);\s*\n\s*void recordWebVital/);
  });
});
