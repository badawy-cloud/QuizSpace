// @vitest-environment jsdom
import React from 'react';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('canvas-confetti', () => ({ default: () => {} }));
vi.mock('gsap', () => {
  const chain: any = new Proxy(() => chain, { get: () => chain });
  return { default: chain, gsap: chain };
});
vi.mock('../../lib/sound', () => ({ playNotificationSound: () => {} }));

const server = vi.hoisted(() => ({
  fetchSecretWordProgress: vi.fn(),
  clearSecretWordStage: vi.fn(),
  acknowledgeSecretWordAd: vi.fn(),
  // The page-level cache the hub fills before the room opens.
  cachedSecretWordProgress: () => null,
  rememberSecretWordProgress: () => {},
  prefetchSecretWordProgress: (...args: unknown[]) => server.fetchSecretWordProgress(...args),
}));

vi.mock('../../lib/secretWordProgress', () => server);
vi.mock('../../lib/ads/rewardedAd', () => ({
  resolveAdProvider: () => ({ id: 'stub', isConfigured: () => false, showRewardedAd: async () => 'no_provider' }),
  showStageBreakAd: async () => 'no_provider',
}));

import { SecretWordGame } from './SecretWordGame';
import { ThemeProvider, useTheme } from '../../context/ThemeContext';
import { buildStageBoard } from '../../lib/secretWordStageEngine';
import { stageById } from '../../lib/secretWordStages';
import type { GridCell } from '../../lib/secretWordGrid';
import type { SecretWordStage } from '../../lib/secretWordStages';

/** jsdom has no hit testing, so a point maps to the cell with its coordinates. */
function stubHitTesting() {
  (document as unknown as { elementFromPoint: (x: number, y: number) => Element | null }).elementFromPoint = (
    x: number,
    y: number,
  ) => document.querySelector(`[data-cell="${y}-${x}"]`);
}

function drag(from: GridCell, to: GridCell) {
  const grid = screen.getByTestId('sw-grid');
  fireEvent.pointerDown(grid, { clientX: from.col, clientY: from.row, pointerId: 1 });
  fireEvent.pointerMove(grid, { clientX: to.col, clientY: to.row, pointerId: 1 });
  fireEvent.pointerUp(grid, { clientX: to.col, clientY: to.row, pointerId: 1 });
}

const PROGRESS = {
  cleared: [
    { stage: 1, stars: 3, clearedAt: null },
    { stage: 2, stars: 2, clearedAt: null },
  ],
  highestCleared: 2,
  nextStage: 3,
  stagesSinceAd: 2,
  totalStars: 5,
};

describe('the secret word room', () => {
  beforeEach(() => {
    stubHitTesting();
    server.fetchSecretWordProgress.mockReset().mockResolvedValue(PROGRESS);
    server.clearSecretWordStage.mockReset().mockResolvedValue({
      ok: true,
      reason: null,
      stage: 3,
      alreadyCleared: false,
      coinsAwarded: 62,
      xpAwarded: 99,
      starsAwarded: 3,
      progress: { ...PROGRESS, cleared: [...PROGRESS.cleared, { stage: 3, stars: 3, clearedAt: null }], highestCleared: 3, nextStage: 4, stagesSinceAd: 3 },
    });
    server.acknowledgeSecretWordAd.mockReset().mockResolvedValue(null);
  });
  afterEach(() => cleanup());

  it('opens where the member left off', async () => {
    render(<SecretWordGame userId="player-1" />);
    await waitFor(() => expect(screen.getByTestId('secret-word-game').dataset.stage).toBe('3'));
  });

  it('keeps the next stage locked until the one before it is cleared', async () => {
    render(<SecretWordGame userId="player-1" />);
    await waitFor(() => expect(screen.getByTestId('secret-word-game').dataset.stage).toBe('3'));

    fireEvent.click(screen.getByTestId('sw-stages'));
    expect(screen.getByTestId('sw-stage-3').dataset.locked).toBe('false');
    expect(screen.getByTestId('sw-stage-4').dataset.locked).toBe('true');

    fireEvent.click(screen.getByTestId('sw-stage-4'));
    // The board does not move to a locked stage.
    expect(screen.getByTestId('secret-word-game').dataset.stage).toBe('3');
    expect(screen.getByTestId('sw-stage-3').dataset.cleared).toBe('false');
  });

  it('keeps the riddle and the password slots shut until every word is found', async () => {
    const stage = stageById(1)!;
    const board = buildStageBoard(stage);
    render(<SecretWordGame userId="player-1" levelIndex={0} />);

    expect(screen.getByTestId('sw-riddle').textContent).not.toContain(stage.clue);

    board.words.forEach((placed, index) => {
      drag(placed.cells[0], placed.cells[placed.cells.length - 1]);
      expect(screen.getByTestId(`sw-word-${index}`).dataset.found).toBe('true');
      if (index < board.words.length - 1) {
        expect(screen.getByTestId('sw-riddle').textContent).not.toContain(stage.clue);
        expect(screen.queryByTestId('sw-pool')).toBeNull();
      }
    });

    await waitFor(() => expect(screen.getByTestId('sw-riddle').textContent).toContain(stage.clue), { timeout: 3000 });
    expect(screen.getByTestId('sw-pool')).toBeTruthy();
    expect(screen.getByTestId('sw-slots').children).toHaveLength(stage.password.length);
  });

  it('spells the password from the letters the board left and clears the stage once', async () => {
    const stage = stageById(1)!;
    const board = buildStageBoard(stage);
    render(<SecretWordGame userId="player-1" levelIndex={0} />);

    for (const placed of board.words) drag(placed.cells[0], placed.cells[placed.cells.length - 1]);
    await waitFor(() => expect(screen.getByTestId('sw-pool')).toBeTruthy(), { timeout: 3000 });

    const used: number[] = [];
    for (const letter of stage.password) {
      const index = board.pool.findIndex((value, i) => value === letter && !used.includes(i));
      expect(index).toBeGreaterThanOrEqual(0);
      used.push(index);
      fireEvent.click(screen.getByTestId(`sw-pool-${index}`));
    }

    await waitFor(() => expect(screen.getByTestId('sw-done')).toBeTruthy());
    expect(screen.getByTestId('sw-answer').textContent).toBe(stage.password);
    expect(server.clearSecretWordStage).toHaveBeenCalledTimes(1);
    expect(server.clearSecretWordStage.mock.calls[0][0]).toBe(1);
    // Three stars for a clean run.
    expect(screen.getByTestId('sw-stars').querySelectorAll('svg')).toHaveLength(3);
    // No ad provider is configured, so no ad overlay ever appeared.
    expect(screen.queryByTestId('sw-ad')).toBeNull();
  });

  it('never loses the stage over a wrong password, and costs nothing but a star', async () => {
    const stage = stageById(1)!;
    const board = buildStageBoard(stage);
    render(<SecretWordGame userId="player-1" levelIndex={0} />);

    for (const placed of board.words) drag(placed.cells[0], placed.cells[placed.cells.length - 1]);
    await waitFor(() => expect(screen.getByTestId('sw-pool')).toBeTruthy(), { timeout: 3000 });

    const order: number[] = [];
    const used: number[] = [];
    for (const letter of stage.password) {
      const index = board.pool.findIndex((value, i) => value === letter && !used.includes(i));
      used.push(index);
      order.push(index);
    }
    // The last two letters swapped: a real try, wrong by one pair.
    const last = order.length - 1;
    [order[last], order[last - 1]] = [order[last - 1], order[last]];
    for (const index of order) fireEvent.click(screen.getByTestId(`sw-pool-${index}`));

    // Nothing is sent, the stage is not finished, and the letters stay put.
    expect(server.clearSecretWordStage).not.toHaveBeenCalled();
    expect(screen.queryByTestId('sw-done')).toBeNull();
    expect(screen.getByTestId('sw-wrong')).toBeTruthy();
    expect(screen.getByTestId(`sw-slot-${last}`).dataset.wrong).toBe('true');
    expect(screen.getByTestId(`sw-slot-${last - 1}`).dataset.wrong).toBe('true');
    expect(screen.getByTestId('sw-slot-0').dataset.wrong).toBeUndefined();

    // One tap takes out that one letter, the letter after it slides into its
    // place, and the marks are worked out again on the new arrangement.
    fireEvent.click(screen.getByTestId(`sw-slot-${last - 1}`));
    expect(screen.getByTestId(`sw-slot-${last - 1}`).textContent).toBe(stage.password[last - 1]);
    expect(screen.getByTestId(`sw-slot-${last}`).textContent).toBe('·');
    expect(screen.getByTestId(`sw-slot-${last - 1}`).dataset.wrong).toBeUndefined();

    // One letter back and it is right: it clears, once, and the wrong try costs
    // the same as a hint, so two stars.
    fireEvent.click(screen.getByTestId(`sw-pool-${order[last - 1]}`));
    await waitFor(() => expect(screen.getByTestId('sw-done')).toBeTruthy());
    expect(screen.getByTestId('sw-answer').textContent).toBe(stage.password);
    expect(server.clearSecretWordStage).toHaveBeenCalledTimes(1);
    expect(server.clearSecretWordStage).toHaveBeenCalledWith(1, expect.any(Number), 0, 1);
    const stars = Array.from(screen.getByTestId('sw-stars').querySelectorAll('svg'));
    expect(stars).toHaveLength(3);
    expect(stars.filter((star) => star.getAttribute('fill') === 'var(--sw-star)')).toHaveLength(2);
  });

  it('takes a theme without any other change', () => {
    const { unmount } = render(<SecretWordGame userId="player-1" levelIndex={0} theme="dark" />);
    const game = screen.getByTestId('secret-word-game');
    expect(game.dataset.theme).toBe('dark');
    // The board itself follows the theme; the surface styling around it is the
    // separate decision and is not touched here.
    const grid = screen.getByTestId('sw-grid');
    expect(grid.style.background).toContain('26, 58, 43');
    // The surfaces around it come from the same theme: cards, sheet edge, slots.
    expect(game.style.getPropertyValue('--sw-card')).toBe('#12291F');
    expect(game.style.getPropertyValue('--sw-sheet-edge')).toBe('#4A6B52');
    expect(game.style.getPropertyValue('--sw-slot-filled-bg')).toBe('#1C3527');
    unmount();

    render(<SecretWordGame userId="player-1" levelIndex={0} />);
    const light = screen.getByTestId('secret-word-game');
    expect(light.dataset.theme).toBe('light');
    expect(screen.getByTestId('sw-grid').style.background).toContain('252, 247, 234');
    expect(light.style.getPropertyValue('--sw-card')).toBe('#FCF7EA');
    expect(light.style.getPropertyValue('--sw-canvas')).toBe('#F7F0DF');
  });

  it('draws the board in the app theme with nothing passed to the game', () => {
    // The defect this covers: the game used to default to the paper board, so the
    // arcade mounted it without a theme and the app's switch never reached it.
    window.localStorage.setItem('quiz_theme_preference', 'dark');
    render(
      <ThemeProvider>
        <SecretWordGame userId="player-1" levelIndex={0} />
      </ThemeProvider>,
    );

    const game = screen.getByTestId('secret-word-game');
    expect(game.dataset.theme).toBe('dark');
    expect(game.style.getPropertyValue('--sw-card')).toBe('#12291F');
    expect(screen.getByTestId('sw-grid').style.background).toContain('26, 58, 43');
    window.localStorage.clear();
    document.documentElement.classList.remove('dark');
  });

  it('follows the app switch when the theme changes under it', () => {
    window.localStorage.setItem('quiz_theme_preference', 'light');
    const AppSwitch = () => {
      const { darkMode, setDarkMode } = useTheme();
      return (
        <button type="button" onClick={() => setDarkMode(!darkMode)}>
          switch
        </button>
      );
    };
    render(
      <ThemeProvider>
        <AppSwitch />
        <SecretWordGame userId="player-1" levelIndex={0} />
      </ThemeProvider>,
    );

    expect(screen.getByTestId('secret-word-game').dataset.theme).toBe('light');
    fireEvent.click(screen.getByText('switch'));
    const game = screen.getByTestId('secret-word-game');
    expect(game.dataset.theme).toBe('dark');
    expect(game.style.getPropertyValue('--sw-card')).toBe('#12291F');
    window.localStorage.clear();
    document.documentElement.classList.remove('dark');
  });

  it('counts a word once, however many times it is dragged', () => {
    const board = buildStageBoard(stageById(1)!);
    render(<SecretWordGame userId="player-1" levelIndex={0} />);
    const placed = board.words[0];
    drag(placed.cells[0], placed.cells[placed.cells.length - 1]);
    drag(placed.cells[0], placed.cells[placed.cells.length - 1]);
    expect(screen.getByTestId('sw-word-0').dataset.found).toBe('true');
    expect(screen.getByTestId('sw-word-1').dataset.found).toBe('false');
  });
});

describe('the board is played by dragging', () => {
  const stage = stageById(1)!;
  const board = buildStageBoard(stage);
  const grid = () => screen.getByTestId('sw-grid');

  afterEach(() => cleanup());

  it('lights every cell the finger crosses and spells them in the live chip', () => {
    render(<SecretWordGame userId="player-1" levelIndex={0} />);
    const placed = board.words.find((word) => word.cells.length >= 3)!;
    const first = placed.cells[0];
    const third = placed.cells[2];

    fireEvent.pointerDown(grid(), { clientX: first.col, clientY: first.row, pointerId: 1 });
    fireEvent.pointerMove(grid(), { clientX: third.col, clientY: third.row, pointerId: 1 });

    for (const cell of placed.cells.slice(0, 3)) {
      expect(screen.getByTestId(`sw-cell-${cell.row}-${cell.col}`).dataset.selecting).toBe('true');
    }
    expect(screen.getByTestId('sw-live').textContent).toContain(placed.word.slice(0, 3));
    // Nothing is committed until the finger lifts.
    expect(screen.getByTestId(`sw-word-${board.words.indexOf(placed)}`).dataset.found).toBe('false');

    fireEvent.pointerUp(grid(), { clientX: third.col, clientY: third.row, pointerId: 1 });
  });

  it('still finds the word when the finger drifts a row off it', () => {
    // The case that used to kill the selection: a thumb pulled along a word never
    // travels exactly along the row, and the board has to read the lean. This test
    // brings its own board rather than borrowing a ladder stage: the case needs a
    // horizontal word with a row to drift into, and a stage's own geometry is not
    // this test's subject.
    const driftStage: SecretWordStage = {
      id: 1,
      title: 'اختبار الانحراف',
      type: 'كلاسيك',
      difficulty: 'سهل',
      size: 4,
      clue: 'اختبار',
      password: 'سماء',
      accent: '#B45309',
      words: ['كتاب', 'ورقة', 'زهرة'],
      grid: [
        ['ك', 'ت', 'ا', 'ب'],
        ['و', 'ر', 'ق', 'ة'],
        ['ز', 'ه', 'ر', 'ة'],
        ['م', 'ا', 'ء', 'س'],
      ],
      placed: [
        { word: 'كتاب', cells: [[0, 0], [0, 1], [0, 2], [0, 3]] },
        { word: 'ورقة', cells: [[1, 0], [1, 1], [1, 2], [1, 3]] },
        { word: 'زهرة', cells: [[2, 0], [2, 1], [2, 2], [2, 3]] },
      ],
      passwordCells: [[3, 0], [3, 1], [3, 2], [3, 3]],
    };
    const driftBoard = buildStageBoard(driftStage);
    render(<SecretWordGame userId="player-1" stage={driftStage} />);
    const placed = driftBoard.words[0];
    const first = placed.cells[0];
    const last = placed.cells[placed.cells.length - 1];
    const drift = last.row + 1 < driftStage.size ? last.row + 1 : last.row - 1;

    fireEvent.pointerDown(grid(), { clientX: first.col, clientY: first.row, pointerId: 1 });
    fireEvent.pointerMove(grid(), { clientX: last.col, clientY: drift, pointerId: 1 });
    fireEvent.pointerUp(grid(), { clientX: last.col, clientY: drift, pointerId: 1 });

    expect(screen.getByTestId(`sw-word-${driftBoard.words.indexOf(placed)}`).dataset.found).toBe('true');
  });

  it('treats one cell as nothing while there are words still to find', () => {
    render(<SecretWordGame userId="player-1" levelIndex={0} />);
    const first = board.words[0].cells[0];

    fireEvent.pointerDown(grid(), { clientX: first.col, clientY: first.row, pointerId: 1 });
    fireEvent.pointerUp(grid(), { clientX: first.col, clientY: first.row, pointerId: 1 });

    expect(screen.getByTestId('sw-riddle').textContent).not.toContain(stage.clue);
    expect(board.words.map((_, index) => screen.getByTestId(`sw-word-${index}`).dataset.found)).toEqual(
      board.words.map(() => 'false'),
    );
  });

  it('draws the highlighter along a word once it is found', () => {
    render(<SecretWordGame userId="player-1" levelIndex={0} />);
    const placed = board.words[0];

    drag(placed.cells[0], placed.cells[placed.cells.length - 1]);

    const ribbon = screen.getByTestId(`sw-ribbon-${placed.word}`);
    expect(ribbon.getAttribute('stroke-linecap')).toBe('round');
    expect(ribbon.getAttribute('stroke')).toBeTruthy();
    expect(Number(ribbon.getAttribute('stroke-width'))).toBeGreaterThanOrEqual(18);
  });

  it('takes a letter off the board once every word is found, and only then', async () => {
    render(<SecretWordGame userId="player-1" levelIndex={0} />);
    const leftover = board.leftovers[0];
    const wordCell = board.words[0].cells[0];

    // A tap on a word's own cell does nothing while words remain.
    fireEvent.pointerDown(grid(), { clientX: wordCell.col, clientY: wordCell.row, pointerId: 1 });
    fireEvent.pointerUp(grid(), { clientX: wordCell.col, clientY: wordCell.row, pointerId: 1 });
    expect(screen.getByTestId('sw-slot-0').textContent).toBe('·');

    for (const placed of board.words) drag(placed.cells[0], placed.cells[placed.cells.length - 1]);
    await waitFor(() => expect(screen.getByTestId('sw-pool')).toBeTruthy(), { timeout: 3000 });

    fireEvent.pointerDown(grid(), { clientX: leftover.col, clientY: leftover.row, pointerId: 1 });
    fireEvent.pointerUp(grid(), { clientX: leftover.col, clientY: leftover.row, pointerId: 1 });

    expect(screen.getByTestId('sw-slot-0').textContent).toBe(board.pool[0]);
    // That letter is spent, so tapping the same cell again does not place it twice.
    fireEvent.pointerDown(grid(), { clientX: leftover.col, clientY: leftover.row, pointerId: 1 });
    fireEvent.pointerUp(grid(), { clientX: leftover.col, clientY: leftover.row, pointerId: 1 });
    expect(screen.getByTestId('sw-slot-1').textContent).toBe('·');
  });
});
