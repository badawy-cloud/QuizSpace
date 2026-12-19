import React from 'react';
import ScrollStack from '../reactbits/ScrollStack';
import { usePrefersReducedMotion } from '../../hooks/usePrefersReducedMotion';

export interface GuestShowcaseItem {
  title: string;
  description: string;
  image: string;
  imageAlt: string;
  sticker: string;
}

interface GuestShowcaseStackProps {
  items: GuestShowcaseItem[];
  displayFont: string;
  kicker: string;
}

// The four feature cards, held in a React Bits Scroll Stack on the window scroll: each card pins
// near the top of the viewport and the next one slides over it, so a phone visitor sees one card at
// a time instead of a four-screen column. Smooth scroll and snap stay off, so the stack never takes
// the page's scrolling away from the visitor.
//
// Under prefers-reduced-motion the stack is replaced by a plain grid: the pinned transforms are
// scroll-linked motion, and there is nothing here worth making someone motion-sick for.

function ShowcaseCard({ item, displayFont, kicker }: { item: GuestShowcaseItem; displayFont: string; kicker: string }) {
  return (
    <div className="gl3-plain-card">
      <div className="gl3-stack-card">
        <div className="gl3-stack-card__body">
          <div className="gl3-stack-card__kicker">
            <img src={item.sticker} alt="" aria-hidden="true" />
            <span>{kicker}</span>
          </div>
          <h3 className={`gl3-stack-card__title ${displayFont}`}>{item.title}</h3>
          <p className="gl3-stack-card__text">{item.description}</p>
        </div>
        <div className="gl3-stack-card__media">
          <img src={item.image} alt={item.imageAlt} loading="lazy" decoding="async" />
        </div>
      </div>
    </div>
  );
}

function PlainCard({ item, displayFont, kicker }: { item: GuestShowcaseItem; displayFont: string; kicker: string }) {
  return (
    <div className="gl3-plain-card">
      <div className="gl3-stack-card">
        <div className="gl3-stack-card__body">
          <div className="gl3-stack-card__kicker">
            <img src={item.sticker} alt="" aria-hidden="true" />
            <span>{kicker}</span>
          </div>
          <h3 className={`gl3-stack-card__title ${displayFont}`}>{item.title}</h3>
          <p className="gl3-stack-card__text">{item.description}</p>
        </div>
        <div className="gl3-stack-card__media">
          <img src={item.image} alt={item.imageAlt} loading="lazy" decoding="async" />
        </div>
      </div>
    </div>
  );
}

export default function GuestShowcaseStack({ items, displayFont, kicker }: GuestShowcaseStackProps) {
  const reducedMotion = usePrefersReducedMotion();

  if (reducedMotion) {
    return (
      <div className="gl3-stack-fallback">
        {items.map((item) => (
          <PlainCard key={item.title} item={item} displayFont={displayFont} kicker={kicker} />
        ))}
      </div>
    );
  }

  return (
    <ScrollStack
      useWindowScroll
      smoothScroll={false}
      snap={false}
      itemDistance={40}
      itemStackDistance={24}
      stackPosition={110}
      itemScale={0.05}
      baseScale={0.92}
      dimAmount={0.16}
      blurAmount={0}
      tiltAmount={0}
      rotationAmount={0}
      className="gl3-stack"
    >
      {items.map((item) => (
        <ShowcaseCard key={item.title} item={item} displayFont={displayFont} kicker={kicker} />
      ))}
    </ScrollStack>
  );
}
