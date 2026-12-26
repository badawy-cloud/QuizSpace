// @vitest-environment jsdom
import React from 'react';
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render, screen } from '@testing-library/react';
import { CosmoToolChips, type CosmoUiAction } from './CosmoToolChips';
import type { CosmoPalette } from './CosmoPalette';

afterEach(cleanup);

const THEME = { FG: '#0f172a', MUTED: '#64748b', BORDER: '#2AC3BB40', CARD: '#ffffff' } as unknown as CosmoPalette;

const fileAction = (extra: Partial<Extract<CosmoUiAction, { type: 'file' }>> = {}): CosmoUiAction => ({
  type: 'file',
  format: 'pdf',
  title: 'ملخص الخلية',
  content: '# الخلية\n- النواة',
  ...extra,
});

const renderCard = (action: CosmoUiAction) =>
  render(<CosmoToolChips actions={[action]} theme={THEME} isAr />);

describe('Cosmo file card building state', () => {
  it('says the file is being built, and offers no download while it is not there yet', () => {
    const { container } = renderCard(fileAction({ building: true }));
    expect(screen.getByText('بجهّز الملف دلوقتي...')).toBeTruthy();
    expect(container.querySelector('[data-building="true"]')).toBeTruthy();
    expect(container.querySelector('[aria-busy="true"]')).toBeTruthy();
    expect(screen.queryByText('تنزيل')).toBeNull();
  });

  it('drops the building state once the stored link is there', () => {
    const link = { url: 'https://example.supabase.co/object/sign/x', path: 'u1/x.pdf', expiresAt: new Date(Date.now() + 3_600_000).toISOString() };
    const { container } = renderCard(fileAction({ link }));
    expect(screen.queryByText('بجهّز الملف دلوقتي...')).toBeNull();
    expect(container.querySelector('[data-building="true"]')).toBeNull();
    expect(screen.getByText(/الرابط صالح لمدة ساعة/)).toBeTruthy();
    expect(screen.getByText('تنزيل')).toBeTruthy();
  });

  it('clears the building state when storage failed, so the local build stays available', () => {
    const { container } = renderCard(fileAction({ building: false }));
    expect(screen.queryByText('بجهّز الملف دلوقتي...')).toBeNull();
    expect(container.querySelector('[data-building="true"]')).toBeNull();
    expect(screen.getByText('تنزيل')).toBeTruthy();
  });

  it('shows the expired card with its own warning and no building state', () => {
    const link = { url: 'https://example.supabase.co/object/sign/x', path: 'u1/x.pdf', expiresAt: new Date(Date.now() - 60_000).toISOString() };
    const { container } = renderCard(fileAction({ link, building: true }));
    expect(container.querySelector('[data-expired="true"]')).toBeTruthy();
    expect(container.querySelector('[data-building="true"]')).toBeNull();
    expect(screen.getByText('إنشاء الملف من جديد')).toBeTruthy();
  });
});

describe('Cosmo file card that cannot produce the file', () => {
  const expiredLink = { url: 'https://example.supabase.co/object/sign/x', path: 'u1/x.pdf', expiresAt: new Date(Date.now() - 60_000).toISOString() };

  it('offers no download for a restored card whose link expired and whose text was not kept', () => {
    const { container } = renderCard({ type: 'file', format: 'pdf', title: 'ملف كبير', link: expiredLink, contentOmitted: true });
    expect(screen.getByText('الملف ده كبير ومحتفظناش بنصه. اطلب من كوزمو يجدده')).toBeTruthy();
    expect(screen.queryByText('تنزيل')).toBeNull();
    expect(screen.queryByText('إنشاء الملف من جديد')).toBeNull();
    expect(container.querySelector('[data-expired="true"]')).toBeTruthy();
  });

  it('offers no download for a restored card with no link and no stored text', () => {
    renderCard({ type: 'file', format: 'pdf', title: 'ملف كبير', contentOmitted: true });
    expect(screen.getByText('الملف ده كبير ومحتفظناش بنصه. اطلب من كوزمو يجدده')).toBeTruthy();
    expect(screen.queryByText('تنزيل')).toBeNull();
  });

  it('still offers the download while the restored card has a live link', () => {
    const live = { ...expiredLink, expiresAt: new Date(Date.now() + 3_600_000).toISOString() };
    renderCard({ type: 'file', format: 'pdf', title: 'ملف كبير', link: live, contentOmitted: true });
    expect(screen.getByText('تنزيل')).toBeTruthy();
    expect(screen.queryByText('الملف ده كبير ومحتفظناش بنصه. اطلب من كوزمو يجدده')).toBeNull();
  });
});
