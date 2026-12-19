import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('./HomeStorySections.tsx', import.meta.url), 'utf8');

describe('home story sections contract', () => {
  it('shows a drawn file-to-quiz scene rather than a stock photo', () => {
    expect(source).toContain('function FileToQuizArt()');
    expect(source).toContain('FileUp');
    expect(source).not.toContain('unsplash');
  });

  it('shows a classroom scene and the product\'s own badge art', () => {
    expect(source).toContain('function ClassroomArt()');
    expect(source).toContain('function BadgesArt()');
    expect(source).toContain('badges/${name}.webp');
  });

  it('gives every section one clear way out', () => {
    expect(source).toContain('onCreateFromFile');
    expect(source).toContain('onClick={() => onNavigateTab(tab)}');
    expect(source).toContain("tab: 'classrooms'");
    expect(source).toContain("tab: 'achievements'");
  });

  it('keeps the primary buttons solid orange with dark text, per the owner\'s design rule', () => {
    expect(source).toContain('const ctaClass =');
    expect(source).toContain('rounded-full bg-[#EE8361] px-5 py-3 text-xs font-black text-[#14100c]');
  });
});
