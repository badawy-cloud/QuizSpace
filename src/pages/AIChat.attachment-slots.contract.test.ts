import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/AIChat.tsx'), 'utf8');

/**
 * The real sequence this pins: choose file A, then choose file B while A is still being read and saved. The slot has
 * to be claimed at choose time, before any await, or B takes A's place and a two-file merge can never be requested.
 * attachmentSlots.test.ts covers the decision itself; this covers the composer wiring that has to call it in time.
 */
describe('the composer claims an attachment slot at choose time', () => {
  const handlerStart = source.indexOf('const handleAttachmentFile');
  const claimAt = source.indexOf('claimAttachmentSlot(selectedAttachmentRef.current, extraAttachmentRef.current');
  const readAt = source.indexOf('reader.readAsDataURL(file)');

  it('claims the slot synchronously, before the file is read', () => {
    expect(handlerStart).toBeGreaterThan(-1);
    expect(claimAt).toBeGreaterThan(handlerStart);
    expect(readAt).toBeGreaterThan(claimAt);
  });

  it('has no await between the file being chosen and the slot being claimed', () => {
    // An await here is the defect: the ref would still be empty when a second file is chosen.
    expect(source.slice(handlerStart, claimAt)).not.toMatch(/\bawait\b/);
  });

  it('records the claim on the ref the next file will see', () => {
    expect(source.slice(claimAt, readAt)).toContain('selectedAttachmentRef.current = reservation');
    expect(source.slice(claimAt, readAt)).toContain('extraAttachmentRef.current = reservation');
  });

  it('saves the file into the slot it claimed, not always the first one', () => {
    expect(source.slice(claimAt)).toContain("if (slot === 'extra')");
  });
});
