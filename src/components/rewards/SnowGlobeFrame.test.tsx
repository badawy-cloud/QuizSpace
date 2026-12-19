import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { SnowGlobeFrame } from './SnowGlobeFrame';

// No WebGL2 in this environment, which is exactly the path a member on an old phone gets.
// The frame has to degrade to the photo they already had, never to an empty square.
describe('SnowGlobeFrame', () => {
  it('renders the member photo when the globe cannot be drawn', () => {
    const html = renderToStaticMarkup(
      <SnowGlobeFrame photoUrl="https://example.test/avatar.webp" label="Youssef" />
    );
    expect(html).toContain('https://example.test/avatar.webp');
    expect(html).toContain('object-cover');
  });

  it('renders the initial when there is no photo yet', () => {
    const html = renderToStaticMarkup(<SnowGlobeFrame initial="Y" />);
    expect(html).toContain('>Y<');
  });
});
