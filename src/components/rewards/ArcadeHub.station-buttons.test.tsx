import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { renderToStaticMarkup } from 'react-dom/server';
import { ArcadeHub } from './ArcadeHub';

// The lobby cards used to be a div with an onClick and a span for the call to
// action, so the only control that started a game could not be reached by
// keyboard or announced by a screen reader. Each station now ends in a real
// «ابدأ اللعب» button (the leaderboard keeps its own label), and the card
// stays clickable for the mouse.
const STATIONS = [
  { label: 'ابدأ اللعب', guide: 'games-hunter' },
  { label: 'ابدأ اللعب', guide: 'games-secret' },
  { label: 'ابدأ اللعب', guide: 'games-memory' },
  { label: 'ابدأ اللعب', guide: 'games-wheel' },
  { label: 'عرض لوحة الصدارة والمسار', guide: 'games-leaderboard' },
];

const source = readFileSync(new URL('./ArcadeHub.tsx', import.meta.url), 'utf8');

describe('the arcade hub starts every station from a real button', () => {
  const html = renderToStaticMarkup(<ArcadeHub userId="" />);

  it('renders one labelled submit-safe button per station', () => {
    for (const { label } of STATIONS) {
      expect(html).toMatch(new RegExp(`<button[^>]*type="button"[^>]*>${label}</button>`));
    }
  });

  it('leaves no station call to action as a clickable span', () => {
    expect(source).not.toMatch(/<span[^>]*group-hover:translate-x-1[^>]*>/);
    for (const { label } of STATIONS) {
      expect(source).not.toMatch(new RegExp(`<span[^>]*>\\s*${label}\\s*</span>`));
    }
  });

  it('keeps the card itself clickable so the whole tile still opens the station', () => {
    for (const { guide } of STATIONS) {
      expect(html).toContain(`data-guide="${guide}"`);
    }
  });
});

describe('the games page carries no gift box', () => {
  const html = renderToStaticMarkup(<ArcadeHub userId="" />);

  it('renders no mystery chest card', () => {
    expect(html).not.toContain('صندوق الغموض اليومي');
    expect(html).not.toContain('ادخل غرفة الصندوق');
    expect(source).not.toContain('صندوق الغموض اليومي');
  });

  it('takes the old chest room out of the guide too', () => {
    // The card was removed and the guide's button used to open the room the card
    // led to. The room is gone from the hub, so the button opens a game instead.
    expect(html).toContain('data-guide="games-guide"');
    expect(source).toContain('targetRoom="secret"');
    expect(source).not.toContain('targetRoom="chest"');
    expect(source).not.toContain('MysteryChestRoom');
  });
});
