import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// The untouched corner stays a still. The reveal's own budget still starts only once it draws.
const source = readFileSync(join(process.cwd(), 'src/components/rewards/QuizGiftBox.tsx'), 'utf8');
const widget = readFileSync(join(process.cwd(), 'src/components/rewards/DailyBoxWidget.tsx'), 'utf8');

describe('the gift box scene', () => {
  it('leaves the scene unloaded until the member reaches for the corner box', () => {
    expect(source).toContain('if (startOpen || deferScene) return undefined;');
    expect(source).not.toContain('requestIdleCallback');
    expect(widget).toContain('deferScene={!sceneRequested}');
    expect(widget).toContain('onMouseEnter={requestScene}');
    expect(widget).toContain('onFocus={requestScene}');
    expect(widget).toMatch(/const handleTap = useCallback\(\(\) => \{\s*requestScene\(\)/);
  });

  it('shares one scene import between the corner and the reveal', () => {
    expect(source).toContain('let giftBoxScene: Promise<unknown> | null = null;');
    expect(source).toContain('if (!giftBoxScene) giftBoxScene = import(');
    expect(source).toContain('loadChunkWithRecovery(() => loadGiftBoxScene()');
  });

  it('starts the reveal cap only once the scene is drawing', () => {
    expect(source).toContain('const [sceneDrawing, setSceneDrawing] = useState(false);');
    expect(source).toMatch(/requestAnimationFrame\(\(\) => \{\s*second = requestAnimationFrame/);
    expect(source).toContain('const budget = sceneDrawing ? GIFT_BOX_REVEAL_CAP_MS : GIFT_BOX_SCENE_WAIT_MS;');
    expect(source).toMatch(/\[open, unavailable, sceneDrawing\]/);
  });

  it('still has an outer wait, so a scene that never arrives cannot swallow the reward', () => {
    expect(source).toContain('export const GIFT_BOX_SCENE_WAIT_MS = 12000;');
    expect(source).toMatch(/setTimeout\(\(\) => setRevealed\(true\), budget\)/);
  });
});
