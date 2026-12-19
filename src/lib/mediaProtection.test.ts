import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const read = (p: string) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');

describe('media protection contract', () => {
  const lib = read('lib/mediaProtection.ts');
  it('cancels contextmenu/dragstart on media and hardens videos', () => {
    expect(lib).toContain("'contextmenu'");
    expect(lib).toContain("'dragstart'");
    expect(lib).toContain('nodownload');
    expect(lib).toContain('disablePictureInPicture');
    expect(lib).toContain('data-allow-download');
  });
  it('is installed at app boot and CSS disables touch callout', () => {
    expect(read('main.tsx')).toContain('installMediaProtection();');
    expect(read('index.css')).toContain('-webkit-touch-callout: none');
  });
});
