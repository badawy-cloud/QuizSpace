import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const helper = readFileSync(new URL('./runWhenIdle.ts', import.meta.url), 'utf8');
const badges = readFileSync(new URL('../hooks/useNotificationsRealtime.ts', import.meta.url), 'utf8');
const header = readFileSync(new URL('../components/ios27/IOS27Header.tsx', import.meta.url), 'utf8');
const app = readFileSync(new URL('../App.tsx', import.meta.url), 'utf8');

describe('the badge counts wait for idle', () => {
  it('has one helper that waits for load and then an idle slot', () => {
    expect(helper).toContain('requestIdleCallback');
    expect(helper).toContain("window.addEventListener('load', run, { once: true })");
    expect(helper).toContain("document.readyState === 'complete'");
  });

  it('keeps the offer popup out of the boot burst too', () => {
    expect(app).toMatch(/runWhenIdle\(\(\) => \{[\s\S]{0,120}getPublishedOffers/);
  });

  it('is used by both header badge reads', () => {
    expect(badges).toContain('runWhenIdle(() => {');
    expect(badges).toMatch(/runWhenIdle\(\(\) => \{[\s\S]{0,200}direct_messages/);
    expect(header).toContain('runWhenIdle(() => void fetchCount())');
  });
});
