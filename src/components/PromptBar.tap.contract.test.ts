import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const promptBar = readFileSync(resolve(process.cwd(), 'src/components/PromptBar.jsx'), 'utf8');
const aiChat = readFileSync(resolve(process.cwd(), 'src/pages/AIChat.tsx'), 'utf8');
const showcase = readFileSync(resolve(process.cwd(), 'src/components/cosmo/CosmoQuizShowcase.tsx'), 'utf8');
const hero = readFileSync(resolve(process.cwd(), 'src/components/cosmo/CosmoWelcomeHero.tsx'), 'utf8');
const promptCss = readFileSync(resolve(process.cwd(), 'src/components/PromptBar.css'), 'utf8');

describe('Cosmo mobile tap + glow contract (owner 2026-12-28)', () => {
  it('effort («متوسط») tap opens menu only: stops propagation, never focuses textarea', () => {
    const effortButton = promptBar.slice(promptBar.indexOf('aria-label={labels.chooseEffort}'));
    const handler = effortButton.slice(0, effortButton.indexOf('</button>'));
    expect(handler).toContain('e.stopPropagation()');
    expect(handler).toContain('setEffortOpen');
    expect(handler).not.toContain('focusInput()');
  });

  it('field click focuses only when the field/textarea itself is tapped', () => {
    expect(promptBar).toContain('e.target === e.currentTarget || e.target === inputRef.current');
    expect(promptBar).not.toContain('onClick={focusInput}');
  });

  it('eye/incognito and preview buttons act on normal tap, no navigation/long-press', () => {
    expect(aiChat).toContain('onPointerDown={e => e.stopPropagation()}');
    expect(aiChat).toContain('min-h-11 min-w-11 touch-manipulation');
    expect(showcase).toContain('aria-expanded={showPreview}');
    expect(showcase).toContain('e.stopPropagation(); setShowPreview');
  });

  it('no giant glowing scrim/blank region in Cosmo empty state', () => {
    expect(aiChat).not.toContain('-mb-[140px] h-[140px]');
    expect(hero).not.toContain('min-h-full');
    expect(hero).not.toContain('m-auto w-full');
  });

  it('plus/attach tap never opens keyboard, and image attach is its own row', () => {
    const plus = promptBar.slice(promptBar.indexOf('aria-label={labels.addSources}'));
    const handler = plus.slice(0, plus.indexOf('</button>'));
    expect(handler).toContain('e.stopPropagation()');
    expect(handler).toContain('inputRef.current?.blur()');
    expect(handler).not.toContain('focusInput()');
    expect(promptBar).toContain('if (!row.attach) focusInput()');
    expect(promptBar).toContain('onAttach?.(row.attach)');
    expect(aiChat).toContain("attach: 'image'");
    expect(aiChat).toContain("attach: 'file'");
    expect(aiChat).toContain("kind === 'image') imageInputRef.current?.click()");
    expect(aiChat).toContain('data:${selectedAttachment.mimeType};base64,');
  });

  it('composer has no green glow/sparkles', () => {
    expect(promptBar).not.toContain('prompt-bar__sparks');
    expect(promptCss).not.toContain('.prompt-bar__sparks');
    expect(promptCss).not.toContain('.prompt-bar__field::before');
    expect(promptCss).not.toContain('0 10px 28px color-mix(in srgb, var(--pb-spark)');
  });
});
