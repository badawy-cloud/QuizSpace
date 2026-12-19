import React, { useEffect, useRef, useState } from 'react';
import { decideGuide, guideSelector, markGuideShown, mergeGuideStates, readGuideState, writeGuideState, type GuideMode, type GuideState, type GuideStep, type GuideUpdate } from '../../lib/appGuide';
import { loadServerGuideState, recordGuideShown } from '../../lib/appGuideServer';
import { lazyWithChunkRecovery } from '../../lib/lazyChunk';
import { waitForAnyElement, type WaitHandle } from './waitForTarget';

const RobotGuide = lazyWithChunkRecovery(() => import('./RobotGuide'), 'robot-guide');
const SHOW_DELAY_MS = 900;
const MOUNT_CEILING_MS = 20000;

type Card = GuideStep | GuideUpdate;
interface GuideEntryProps {
  tab: string;
  userId: string | null | undefined;
  lang: 'ar' | 'en';
  suppressed?: boolean;
}

/** Decide eligibility on the shell, without loading the robot UI. Import it only as an eligible
 * guide opens, after its target (and Explore's cards or empty state) have had a chance to paint. */
export function GuideEntry({ tab, userId, lang, suppressed }: GuideEntryProps) {
  const serverRef = useRef<{ userId: string; state: GuideState } | null>(null);
  const [view, setView] = useState<{ tab: string; userId: GuideEntryProps['userId']; mode: GuideMode; cards: Card[]; onShown: () => void } | null>(null);

  useEffect(() => {
    setView(null);
    if (suppressed) return;
    let cancelled = false;
    let timer = 0;
    let first = 0;
    let second = 0;
    let waiting: WaitHandle | undefined;
    let waitingForCards: WaitHandle | undefined;

    const attempt = async () => {
      const known = serverRef.current;
      const server = known && known.userId === userId ? known.state : await loadServerGuideState(userId);
      if (cancelled) return;
      if (userId && server) serverRef.current = { userId, state: server };
      const base = mergeGuideStates(readGuideState(window.localStorage, userId), server);
      const next = decideGuide(tab, base);
      if (!next) return;
      const all: Card[] = next.kind === 'intro' ? next.steps : next.updates;
      const target = (card: Card) => (card as GuideStep).target;
      const atPaint = () => {
        first = requestAnimationFrame(() => {
          second = requestAnimationFrame(() => {
            if (cancelled) return;
            const cards = all.filter(card => !target(card) || document.querySelector(guideSelector(target(card)!)));
            if (!cards.length) return;
            const onShown = () => {
              const shown = markGuideShown(tab, next, base);
              writeGuideState(window.localStorage, userId, shown);
              const fresh = shown.updates.filter(id => !base.updates.includes(id));
              const remembered = serverRef.current;
              if (remembered && remembered.userId === userId) {
                remembered.state = mergeGuideStates(remembered.state, { intro: next.kind === 'intro' ? [tab] : [], updates: fresh });
              }
              void recordGuideShown(next.kind === 'intro' ? tab : null, fresh);
            };
            setView({ tab, userId, mode: next, cards, onShown });
          });
        });
      };
      const afterContent = () => {
        if (tab !== 'explore') { atPaint(); return; }
        waitingForCards = waitForAnyElement(['[data-guide-content-ready="explore"]'], { timeoutMs: MOUNT_CEILING_MS, onFound: atPaint });
      };
      if (all.some(card => !target(card))) { afterContent(); return; }
      const selectors = all.flatMap(card => target(card) ? [guideSelector(target(card)!)] : []);
      waiting = waitForAnyElement(selectors, { timeoutMs: MOUNT_CEILING_MS, onFound: afterContent });
    };
    timer = window.setTimeout(() => { void attempt(); }, SHOW_DELAY_MS);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
      waiting?.cancel();
      waitingForCards?.cancel();
      cancelAnimationFrame(first);
      cancelAnimationFrame(second);
    };
  }, [tab, userId, suppressed]);

  if (suppressed || !view || tab !== view.tab || userId !== view.userId) return null;
  return (
    <React.Suspense fallback={null}>
      <RobotGuide key={tab} mode={view.mode} cards={view.cards} lang={lang} onShown={view.onShown} />
    </React.Suspense>
  );
}
