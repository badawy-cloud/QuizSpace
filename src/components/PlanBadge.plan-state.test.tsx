import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import PlanBadge from './PlanBadge';

// What the account header wears in each of the three states.
describe('the plan chip never paints an unread plan as Free', () => {
  it('unknown says it is still reading, and is not the Free label', () => {
    const html = renderToStaticMarkup(
      <PlanBadge isPremium={false} planKnown={false} planName={undefined} isAr />,
    );
    expect(html).toContain('data-plan-state="unknown"');
    expect(html).toContain('بنتأكد من خطتك…');
    expect(html).not.toContain('الخطة المجانية');
  });

  it('paid names the plan', () => {
    const html = renderToStaticMarkup(
      <PlanBadge isPremium planKnown planName="Diamond" isAr />,
    );
    expect(html).toContain('data-plan-state="paid"');
    expect(html).toContain('خطة Diamond');
    expect(html).not.toContain('الخطة المجانية');
  });

  it('a read free plan says Free, and that is the only state that does', () => {
    const html = renderToStaticMarkup(
      <PlanBadge isPremium={false} planKnown planName="Free" isAr />,
    );
    expect(html).toContain('data-plan-state="free"');
    expect(html).toContain('الخطة المجانية');
  });
});
