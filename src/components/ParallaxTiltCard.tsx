import React, { useRef } from 'react';
import { useGSAP } from '@gsap/react';
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(useGSAP, ScrollTrigger);

interface ParallaxTiltCardProps {
  key?: React.Key;
  children: React.ReactNode;
  className?: string;
  onClick?: (e: React.MouseEvent<HTMLDivElement>) => void;
  idx?: number;
  initial?: any;
  whileInView?: any;
  viewport?: any;
}

export default function ParallaxTiltCard({
  children,
  className = '',
  onClick,
  idx = 0,
}: ParallaxTiltCardProps) {
  const cardRef = useRef<HTMLDivElement>(null);
  const glareRef = useRef<HTMLDivElement>(null);

  const { contextSafe } = useGSAP({ scope: cardRef });

  const handleMouseMove = contextSafe((e: React.MouseEvent<HTMLDivElement>) => {
    if (!cardRef.current) return;
    const card = cardRef.current;
    const rect = card.getBoundingClientRect();
    const width = rect.width;
    const height = rect.height;
    
    const mouseX = e.clientX - rect.left;
    const mouseY = e.clientY - rect.top;

    const x = Math.round((mouseX / width) * 100);
    const y = Math.round((mouseY / height) * 100);

    if (glareRef.current) {
      glareRef.current.style.background = `radial-gradient(circle 220px at ${x}% ${y}%, rgba(255, 255, 255, 0.15), transparent)`;
    }

    gsap.to(card, {
      boxShadow: '0 18px 42px -24px color-mix(in srgb, var(--color-primary) 42%, transparent), 0 0 28px color-mix(in srgb, var(--color-primary) 14%, transparent)',
      duration: 0.22,
      ease: 'power2.out',
      overwrite: 'auto',
    });
  });

  const handleMouseLeave = contextSafe(() => {
    if (!cardRef.current) return;
    gsap.to(cardRef.current, {
      boxShadow: 'var(--app-shadow)',
      duration: 0.55,
      ease: 'power3.out',
      overwrite: 'auto'
    });
  });

  useGSAP(() => {
    const card = cardRef.current;
    if (!card) return;
    const sideOffset = idx !== undefined ? (idx % 2 === 0 ? -50 : 50) : 0;
    const from = { opacity: 0, x: sideOffset, filter: 'blur(3px)' };
    const to = {
      opacity: 1,
      x: 0,
      filter: 'blur(0px)',
      duration: 0.8,
      delay: Math.min((idx % 3) * 0.05, 0.15),
      ease: 'power3.out',
    };
    // A card that is already on screen when it mounts has nothing to reveal. Handing it to a
    // scroll trigger leaves it at the starting state, invisible, until something scrolls.
    const rect = card.getBoundingClientRect();
    const startsOnScreen = rect.top < window.innerHeight && rect.bottom > 0;
    if (startsOnScreen) {
      gsap.fromTo(card, from, to);
      return;
    }
    gsap.fromTo(card, from, {
      ...to,
      scrollTrigger: {
        trigger: card,
        start: 'top 85%',
        toggleActions: 'play none none reverse',
      },
    });
  });

  return (
    <div
      ref={cardRef}
      onMouseMove={handleMouseMove}
      onMouseLeave={handleMouseLeave}
      onClick={onClick}
      className={`group relative duration-350 cursor-pointer glass-card glass-flat-hover ${className}`}
    >
      {/* Flat theme-aware focus border; intentionally no perspective or 3D transform. */}
      <div 
        className="absolute inset-0 rounded-3xl border border-primary/25 opacity-0 group-hover:opacity-100 transition-all duration-300 pointer-events-none"
        style={{ zIndex: 10 }}
      />

      {/* Flat Glass flare follows the pointer without moving the card. */}
      <div 
        ref={glareRef}
        className="absolute inset-0 opacity-0 group-hover:opacity-100 transition-opacity duration-300 pointer-events-none rounded-3xl" 
        style={{
          background: 'radial-gradient(circle 220px at 50% 50%, rgba(255, 255, 255, 0.15), transparent)',
          zIndex: 5
        }}
      />
      {children}
    </div>
  );
}
