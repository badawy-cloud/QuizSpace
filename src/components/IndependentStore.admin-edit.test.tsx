// @vitest-environment jsdom
import React from 'react';
import { act, cleanup, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// The store panel's edit control is a promise that the account can write. The catalog RPCs check
// users.is_admin on the server, so the control is only offered when the server says yes: a member
// who is not the admin must never see a dialog whose save the server will refuse.
const isCurrentStoreAdmin = vi.fn<[], Promise<boolean>>();

vi.mock('../lib/db', () => ({
  activateRewardFrame: vi.fn(async () => ({ success: true })),
  adminSaveRewardFrame: vi.fn(async () => ({ success: true })),
  createRewardPointsOrder: vi.fn(async () => ({ success: true })),
  getRewardInventory: vi.fn(async () => []),
  getRewardPaymentSettings: vi.fn(async () => ({})),
  getRewardStoreItems: vi.fn(async () => [{
    id: 'frame_free_1',
    item_type: 'frame',
    name: 'Soft Halo',
    name_ar: 'هالة ناعمة',
    description: 'A clean, subtle halo for every learner.',
    description_ar: 'هالة بسيطة وناعمة لكل طالب.',
    price_points: 0,
    price_coins: 100,
    price_egp: 0,
    reward_points: 0,
    min_plan: 'free',
    image_url: 'clean-assets-replacement/nature-leaf-transparent.webp',
    css_class: 'frame-free-soft-halo',
    is_active: true,
    sort_order: 1,
  }]),
  isCurrentStoreAdmin: () => isCurrentStoreAdmin(),
  purchaseRewardItem: vi.fn(async () => ({ success: true })),
}));

import { IndependentStore } from './IndependentStore';

async function settle() {
  await act(async () => {
    await Promise.resolve();
    await Promise.resolve();
  });
}

function renderStore() {
  return render(
    <IndependentStore
      userId="user-1"
      isPremium
      planName="diamond"
      rewards={{ points: 10, coins: 10, dailyStreak: 0 }}
      onRewardsChanged={() => {}}
      lang="ar"
    />
  );
}

describe('the store catalog edit control', () => {
  beforeEach(() => {
    isCurrentStoreAdmin.mockReset();
    // framer-motion asks the viewport whether an element is in view; jsdom has no observer.
    (globalThis as any).IntersectionObserver = class {
      observe() {}
      unobserve() {}
      disconnect() {}
      takeRecords() { return []; }
      root = null;
      rootMargin = '';
      thresholds = [];
    };
  });
  afterEach(() => { cleanup(); });

  it('is not offered to an account the server does not call the admin', async () => {
    isCurrentStoreAdmin.mockResolvedValue(false);
    renderStore();
    await settle();
    expect(screen.queryAllByTitle('تعديل المنتج وقيمته')).toHaveLength(0);
    expect(screen.queryAllByText('تعديل')).toHaveLength(0);
  });

  it('is offered to the admin account', async () => {
    isCurrentStoreAdmin.mockResolvedValue(true);
    renderStore();
    await settle();
    expect(screen.getAllByTitle('تعديل المنتج وقيمته').length).toBeGreaterThan(0);
  });
});
