import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const storeSource = readFileSync(new URL('../components/IndependentStore.tsx', import.meta.url), 'utf8');
const profileSource = readFileSync(new URL('../pages/UserProfile.tsx', import.meta.url), 'utf8');
const pickerSource = readFileSync(new URL('../pages/ProfileCustomizationPage.tsx', import.meta.url), 'utf8');

// Where the globe has to appear, and the two things that must stay true of it: it is drawn
// for one frame id only, and on a profile it is drawn only while its catalog row is live.

describe('Snow Globe frame wiring', () => {
  it('sells it in the store as the globe itself, not a picture of a frame', () => {
    expect(storeSource).toContain("import { SnowGlobeFrame } from './rewards/SnowGlobeFrame'");
    expect(storeSource).toContain('isSnowGlobeFrame(item.id)');
    expect(storeSource).toContain('isSnowGlobeFrame(detailsItem.id)');
    expect(storeSource).toContain('<SnowGlobeFrame variant="tile"');
  });

  it('wears it on the profile with the member photo inside the glass', () => {
    expect(profileSource).toContain('<SnowGlobeFrame');
    expect(profileSource).toContain('photoUrl={avatarPhotoSrc}');
    expect(profileSource).toContain(
      'setActiveSnowGlobe(isSnowGlobeFrame(activeId) && allCatalogFrames.some((f: any) => f.id === activeId));'
    );
  });

  it('previews it in the frame picker for members who own it', () => {
    expect(pickerSource).toContain("import { SnowGlobeFrame } from '../components/rewards/SnowGlobeFrame'");
    expect(pickerSource).toContain('isSnowGlobeFrame(activeFrame)');
    expect(pickerSource).toContain('isSnowGlobeFrame(frame.id)');
  });
});
