import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
const css = readFileSync('src/index.css','utf8');
const settings = readFileSync('src/components/ExtraFeatures.tsx','utf8');
describe('motion + contrast guardrails', () => {
  it('settings exposes auto/full/reduced/off', () => {
    expect(settings).toContain('quiz_motion_preference');
    expect(settings).toContain('تقليل الأنيميشن');
  });
  it('lite kills heavy paint', () => {
    expect(css).toContain("html[data-motion='reduced']");
    expect(css).toContain('backdrop-filter:none!important');
    expect(css).toContain('.liquid-sidebar');
    expect(css).toContain('--qs-sidebar-text:#f7f3ea');
  });
});
