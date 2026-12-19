// @vitest-environment jsdom
import { describe, expect, it } from 'vitest';
import { waitForAnyElement } from './waitForTarget';

const tick = () => new Promise((resolve) => setTimeout(resolve, 20));

describe('waitForAnyElement', () => {
  it('hands over an element that mounts later, without asking again on a clock', async () => {
    document.body.innerHTML = '<div id="root"></div>';
    let got: HTMLElement | null = null;
    waitForAnyElement(['[data-guide="late"]'], { timeoutMs: 2000, onFound: (el) => { got = el; } });
    await tick();
    expect(got).toBeNull();
    const el = document.createElement('div');
    el.setAttribute('data-guide', 'late');
    document.getElementById('root')!.appendChild(el);
    await tick();
    expect(got).toBe(el);
  });

  it('gives up at the ceiling instead of waiting for ever', async () => {
    document.body.innerHTML = '<div id="root"></div>';
    let timedOut = false;
    waitForAnyElement(['[data-guide="never"]'], { timeoutMs: 40, onFound: () => { timedOut = false; }, onTimeout: () => { timedOut = true; } });
    await new Promise((resolve) => setTimeout(resolve, 140));
    expect(timedOut).toBe(true);
  });

  it('stops watching when the caller cancels', async () => {
    document.body.innerHTML = '<div id="root"></div>';
    let called = false;
    const wait = waitForAnyElement(['[data-guide="x"]'], {
      timeoutMs: 2000,
      onFound: () => { called = true; },
      onTimeout: () => { called = true; },
    });
    wait.cancel();
    const el = document.createElement('div');
    el.setAttribute('data-guide', 'x');
    document.body.appendChild(el);
    await tick();
    expect(called).toBe(false);
  });

  it('hands over an element that is already on the page', async () => {
    document.body.innerHTML = '<div data-guide="here"></div>';
    let got: HTMLElement | null = null;
    waitForAnyElement(['[data-guide="here"]'], { timeoutMs: 2000, onFound: (el) => { got = el; } });
    expect(got).toBe(document.querySelector('[data-guide="here"]'));
  });
});
