import React from 'react';

/**
 * The games' logos, drawn once as inline SVG.
 *
 * Each mark is brass-and-ink linework in the paper-and-ink family: the ink
 * follows `currentColor` (the `.qs-logo` class paints it from the theme
 * token) and the brass reads the `--qs-brass` token, so the same drawing
 * sits on light paper and on the dark sheet without a second copy. They are
 * designed to stay recognisable at 40px on a lobby card — one bold idea per
 * game, no fine detail that collapses at that size.
 */

interface LogoProps {
  size?: number;
  className?: string;
}

const brass = { stroke: 'var(--qs-brass)' } as const;
const brassFill = { fill: 'var(--qs-brass)' } as const;

/** صياد الكلمات: a magnifier over letterpress tiles, one letter caught. */
export const WordHunterLogo: React.FC<LogoProps> = ({ size = 56, className = '' }) => (
  <svg width={size} height={size} viewBox="0 0 64 64" fill="none" className={`qs-logo ${className}`} aria-hidden="true">
    <rect x="6" y="38" width="15" height="15" rx="3" stroke="currentColor" strokeWidth="2.5" />
    <rect x="24" y="42" width="15" height="15" rx="3" stroke="currentColor" strokeWidth="2.5" opacity="0.55" />
    <text x="13.5" y="50" textAnchor="middle" fontSize="11" fontWeight="900" fill="currentColor" fontFamily="Cairo, sans-serif">ك</text>
    <circle cx="40" cy="26" r="15" stroke="currentColor" strokeWidth="3.5" />
    <circle cx="40" cy="26" r="15" style={brass} strokeWidth="1.2" strokeDasharray="3 5" />
    <line x1="51" y1="37" x2="59" y2="46" stroke="currentColor" strokeWidth="4.5" strokeLinecap="round" />
    <text x="40" y="32" textAnchor="middle" fontSize="16" fontWeight="900" style={brassFill} fontFamily="Cairo, sans-serif">ص</text>
  </svg>
);

/** كلمة السر: a sealed envelope with a brass wax stamp and a keyhole. */
export const SecretWordLogo: React.FC<LogoProps> = ({ size = 56, className = '' }) => (
  <svg width={size} height={size} viewBox="0 0 64 64" fill="none" className={`qs-logo ${className}`} aria-hidden="true">
    <rect x="7" y="16" width="50" height="34" rx="4" stroke="currentColor" strokeWidth="3" />
    <path d="M8 19 L32 36 L56 19" stroke="currentColor" strokeWidth="2.5" strokeLinejoin="round" />
    <circle cx="32" cy="38" r="8.5" style={brass} strokeWidth="2.5" />
    <circle cx="32" cy="36" r="2.6" style={brassFill} />
    <path d="M30.8 38 L33.2 38 L34 43 L30 43 Z" style={brassFill} />
  </svg>
);

/** الذاكرة الفضائية: two stamped medallions, one face up with its star. */
export const CosmicMatchLogo: React.FC<LogoProps> = ({ size = 56, className = '' }) => (
  <svg width={size} height={size} viewBox="0 0 64 64" fill="none" className={`qs-logo ${className}`} aria-hidden="true">
    <circle cx="24" cy="26" r="15" stroke="currentColor" strokeWidth="3" />
    <circle cx="24" cy="26" r="10.5" style={brass} strokeWidth="1.6" strokeDasharray="2.5 4" />
    <path d="M24 19.5 L26 24 L30.8 24.3 L27.1 27.2 L28.3 31.8 L24 29.2 L19.7 31.8 L20.9 27.2 L17.2 24.3 L22 24 Z" style={brassFill} />
    <circle cx="44" cy="42" r="13" stroke="currentColor" strokeWidth="3" opacity="0.6" />
    <text x="44" y="48" textAnchor="middle" fontSize="15" fontWeight="900" fill="currentColor" opacity="0.6" fontFamily="Cairo, sans-serif">؟</text>
  </svg>
);

/** عجلة الحظ: a brass-rimmed paper wheel with its pointer. */
export const SpinWheelLogo: React.FC<LogoProps> = ({ size = 56, className = '' }) => (
  <svg width={size} height={size} viewBox="0 0 64 64" fill="none" className={`qs-logo ${className}`} aria-hidden="true">
    <circle cx="32" cy="35" r="21" stroke="currentColor" strokeWidth="3" />
    <circle cx="32" cy="35" r="21" style={brass} strokeWidth="1.2" strokeDasharray="2 6" />
    <path d="M32 14 L32 56 M11 35 L53 35 M17.2 20.2 L46.8 49.8 M46.8 20.2 L17.2 49.8" stroke="currentColor" strokeWidth="1.8" opacity="0.65" />
    <circle cx="32" cy="35" r="5" style={brassFill} />
    <path d="M32 3 L37 12 L27 12 Z" style={brassFill} />
  </svg>
);

/** لوحة المتصدرين: a podium with the brass cup on the middle step. */
export const LeaderboardLogo: React.FC<LogoProps> = ({ size = 56, className = '' }) => (
  <svg width={size} height={size} viewBox="0 0 64 64" fill="none" className={`qs-logo ${className}`} aria-hidden="true">
    <path d="M24 8 h16 v6 a8 8 0 0 1 -16 0 Z" style={brass} strokeWidth="2.6" strokeLinejoin="round" />
    <path d="M24 10 h-5 a5 5 0 0 0 5.5 6 M40 10 h5 a5 5 0 0 1 -5.5 6" style={brass} strokeWidth="2.2" />
    <path d="M32 22 v5 M26 30 h12" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" />
    <path d="M8 56 V42 h14 V34 h20 v8 h14 v14" stroke="currentColor" strokeWidth="3" strokeLinejoin="round" />
    <path d="M6 56 h52" stroke="currentColor" strokeWidth="3" strokeLinecap="round" />
  </svg>
);
