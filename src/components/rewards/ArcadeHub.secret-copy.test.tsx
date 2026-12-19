import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { ArcadeHub } from './ArcadeHub';

// The room is a word grid now: find every word by dragging, with no clock, and
// the riddle only shows once they are all found. The hub card has to say that
// and nothing else, or it promises a game the room does not play.
describe('the secret word card describes the room as it is', () => {
  const html = renderToStaticMarkup(<ArcadeHub userId="" />);

  it('no longer promises a meaning clue up front', () => {
    expect(html).not.toContain('دليل يقولك معنى الكلمة');
    expect(html).not.toContain('ولما تكمّل آخر حرف تظهر الفزورة');
  });

  it('says the words are found by dragging, with no clock, before the riddle', () => {
    expect(html).toContain('بالشد');
    expect(html).toContain('من غير وقت');
    expect(html).toContain('ولما تلاقيها كلها تظهر الفزورة');
  });
});
