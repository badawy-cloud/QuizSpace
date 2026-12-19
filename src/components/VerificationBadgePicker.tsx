import React from 'react';
import { createPortal } from 'react-dom';
import { Check, LockKeyhole, X } from 'lucide-react';
import { showToast } from './Toast';
import { VerificationBadge, VerificationBadgeData } from './VerificationBadge';
import { UserBadge } from './UserBadge';

/**
 * Telegram-Premium-style mark picker.
 *
 * The panel is rendered through a portal into `document.body` and positioned
 * with `fixed` coordinates computed from the badge button's on-screen rect.
 * That keeps it above every page layer (profile cards, buttons, sticky bars)
 * and lets us clamp it inside the viewport instead of letting it run off the
 * left edge in RTL or sit on top of the profile action buttons.
 *
 * Placement rules:
 *  - enough room under the badge: open below it, aligned to the button's
 *    inline-start edge, clamped to the viewport with an 8px margin;
 *  - not enough room (phone landscape / short viewports): center the panel so
 *    it stays fully on screen and never overlaps the profile action row.
 *
 * Tapping outside the panel (or the badge button) or pressing Escape closes it.
 */
export type ProfileMarkChoice = { tier: 'none' | 'premium'; badgeId: string | null };

const PANEL_MAX_WIDTH = 288; // 18rem
const EDGE_GAP = 8;
const MIN_SPACE_BELOW = 240;

type PickerPlacement = {
  mode: 'anchored' | 'modal';
  top: number;
  left: number;
  width: number;
  maxHeight: number;
  offX: number;
  vw: number;
};

const clamp = (value: number, min: number, max: number) => Math.min(Math.max(value, min), max);

export default function VerificationBadgePicker({
  badges,
  selectedId,
  selectedTier = 'none',
  isPremium,
  canSelect,
  lang,
  onSelect,
  onClose,
  anchorRef,
}: {
  badges: VerificationBadgeData[];
  selectedId?: string | null;
  selectedTier?: string;
  isPremium: boolean;
  canSelect: boolean;
  lang: 'ar' | 'en';
  onSelect?: (choice: ProfileMarkChoice) => void;
  onClose?: () => void;
  /** The badge button the panel hangs off. */
  anchorRef?: React.RefObject<HTMLElement | null>;
}) {
  const isAr = lang === 'ar';
  const panelRef = React.useRef<HTMLDivElement>(null);
  const [placement, setPlacement] = React.useState<PickerPlacement | null>(null);

  const measure = React.useCallback(() => {
    if (typeof window === 'undefined') return;
    // On phones the page can be panned sideways (visual viewport offset from the layout viewport);
    // fixed coordinates must follow the part of the page the user can actually see.
    const vv = window.visualViewport;
    const offX = vv ? Math.max(0, vv.offsetLeft) : 0;
    const vw = Math.min(window.innerWidth, vv ? vv.width : window.innerWidth, document.documentElement.clientWidth || window.innerWidth);
    const vh = window.innerHeight;
    const width = Math.min(PANEL_MAX_WIDTH, vw - EDGE_GAP * 2);
    const anchor = anchorRef?.current;
    const rect = anchor ? anchor.getBoundingClientRect() : null;
    const spaceBelow = rect ? vh - rect.bottom - EDGE_GAP * 2 : 0;

    if (!rect || spaceBelow < MIN_SPACE_BELOW || vw < 520) {
      // Short viewport (phone landscape) or the badge sits near the bottom:
      // center the panel so it stays fully on screen.
      setPlacement({
        mode: 'modal',
        top: 0,
        left: 0,
        width,
        maxHeight: Math.max(180, Math.min(vh - EDGE_GAP * 2, 560)),
        offX,
        vw,
      });
      return;
    }

    const left = clamp(
      isAr ? rect.right - width : rect.left,
      offX + EDGE_GAP,
      Math.max(offX + EDGE_GAP, offX + vw - width - EDGE_GAP)
    );
    setPlacement({ mode: 'anchored', top: rect.bottom + EDGE_GAP, left, width, maxHeight: spaceBelow, offX, vw });
  }, [anchorRef, isAr]);

  React.useLayoutEffect(() => {
    measure();
    window.addEventListener('resize', measure);
    window.addEventListener('orientationchange', measure);
    // capture: catch scrolling of any ancestor container too.
    window.addEventListener('scroll', measure, true);
    window.visualViewport?.addEventListener('resize', measure);
    window.visualViewport?.addEventListener('scroll', measure);
    return () => {
      window.visualViewport?.removeEventListener('resize', measure);
      window.visualViewport?.removeEventListener('scroll', measure);
      window.removeEventListener('resize', measure);
      window.removeEventListener('orientationchange', measure);
      window.removeEventListener('scroll', measure, true);
    };
  }, [measure]);

  React.useEffect(() => {
    const onPointerDown = (event: MouseEvent | TouchEvent) => {
      const target = event.target as Node | null;
      if (!target) return;
      // The panel lives in a portal, so check it and the badge button directly.
      if (panelRef.current?.contains(target)) return;
      if (anchorRef?.current?.contains(target)) return;
      onClose?.();
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose?.();
    };
    document.addEventListener('mousedown', onPointerDown);
    document.addEventListener('touchstart', onPointerDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      document.removeEventListener('touchstart', onPointerDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  }, [onClose, anchorRef]);

  const choose = (choice: ProfileMarkChoice) => {
    if (!isPremium) {
      showToast('info', isAr ? 'علامات التوثيق متاحة للباقات المدفوعة فقط.' : 'Verification marks are available on paid plans only.');
      return;
    }
    if (canSelect) onSelect?.(choice);
  };

  const noImageSelected = !selectedId;
  const purpleActive = noImageSelected && selectedTier === 'premium';

  const cardClass = (active: boolean) =>
    `relative flex h-14 w-full items-center justify-center rounded-xl border transition ${
      active
        ? 'border-violet-400 bg-violet-500/15 ring-2 ring-violet-400/35'
        : 'border-slate-200/80 bg-white/70 hover:border-violet-300 dark:border-slate-700 dark:bg-slate-900/60'
    }`;

  const activeCheck = (
    <span className="absolute -end-1 -top-1 rounded-full bg-violet-600 p-0.5 text-white shadow-md"><Check className="h-3 w-3" /></span>
  );
  const lockOverlay = !isPremium && (
    <span className="absolute inset-0 flex items-center justify-center rounded-xl bg-slate-950/20">
      <LockKeyhole className="h-4 w-4 text-rose-500 drop-shadow-lg" />
    </span>
  );

  if (typeof document === 'undefined') return null;
  // useLayoutEffect measures before paint, so this only skips the very first
  // render pass.
  if (!placement) return null;

  const panel = (
    <div
      ref={panelRef}
      role="dialog"
      aria-label={isAr ? 'علامات التوثيق' : 'Verification marks'}
      aria-modal={placement.mode === 'modal' ? true : undefined}
      dir={isAr ? 'rtl' : 'ltr'}
      style={{
        position: 'fixed',
        top: placement.mode === 'anchored' ? placement.top : undefined,
        left: placement.mode === 'anchored' ? placement.left : undefined,
        width: placement.width,
        maxHeight: placement.maxHeight,
      }}
      className="z-[1300] overflow-y-auto overscroll-contain rounded-2xl border border-violet-300/50 bg-white p-3 text-start shadow-2xl dark:border-violet-400/25 dark:bg-slate-950"
    >
      <div className="mb-2 flex items-center justify-between gap-2">
        <div>
          <h3 className="text-xs font-black text-slate-900 dark:text-white">{isAr ? 'علامات التوثيق' : 'Verification Marks'}</h3>
          <p className="mt-0.5 text-xs font-bold text-slate-500">{isAr ? 'اضغط على العلامة لاختيارها' : 'Tap a mark to select it'}</p>
        </div>
        {onClose && (
          <button type="button" onClick={onClose} className="rounded-lg p-1 text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-900" aria-label={isAr ? 'إغلاق' : 'Close'}>
            <X className="h-4 w-4" />
          </button>
        )}
      </div>

      <div className="grid grid-cols-3 gap-2">
        <button
          type="button"
          onClick={() => choose({ tier: 'premium', badgeId: null })}
          className="min-w-0 text-center transition hover:-translate-y-0.5"
          aria-label={isAr ? 'اختيار التيك البنفسجي' : 'Select the purple check'}
        >
          <div className={cardClass(purpleActive)}>
            <UserBadge tier="premium" size="lg" showTooltip={false} badgeColor="purple" />
            {purpleActive && activeCheck}
            {lockOverlay}
          </div>
        </button>

        {badges.map((badge) => {
          const active = selectedId === badge.id;
          return (
            <button
              key={badge.id}
              type="button"
              onClick={() => choose({ tier: 'none', badgeId: badge.id })}
              className="min-w-0 text-center transition hover:-translate-y-0.5"
              aria-label={isPremium ? (isAr ? `اختيار ${badge.nameAr}` : `Select ${badge.name}`) : (isAr ? 'مقيدة للباقات المدفوعة' : 'Paid plan only')}
            >
              <div className={cardClass(active)}>
                <VerificationBadge badge={badge} size="lg" lang={lang} showLabel={false} />
                {active && activeCheck}
                {lockOverlay}
              </div>
            </button>
          );
        })}
      </div>

      {badges.length === 0 && (
        <p className="mt-2 text-center text-xs font-bold text-slate-500">
          {isAr ? 'تعذر تحميل بقية العلامات حالياً.' : 'Other marks could not be loaded right now.'}
        </p>
      )}

      {canSelect && (
        <button
          type="button"
          onClick={() => choose({ tier: 'none', badgeId: null })}
          className="mt-3 inline-flex w-full items-center justify-center gap-2 rounded-xl border border-slate-200 px-3 py-2 text-xs font-black text-slate-600 hover:bg-slate-50 dark:border-slate-800 dark:text-slate-300 dark:hover:bg-slate-900"
        >
          <X className="h-3.5 w-3.5" />
          {isAr ? 'إزالة العلامة' : 'Remove mark'}
        </button>
      )}
    </div>
  );

  if (placement.mode === 'modal') {
    return createPortal(
      <div className="fixed inset-y-0 z-[1300] flex items-center justify-center bg-slate-900/50 p-4 backdrop-blur-sm" style={{ left: placement.offX, width: placement.vw }}>
        {panel}
      </div>,
      document.body
    );
  }

  return createPortal(panel, document.body);
}
