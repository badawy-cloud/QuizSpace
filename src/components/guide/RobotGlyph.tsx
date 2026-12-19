import React from 'react';

/**
 * Flat stand-in for the 3D guide robot.
 *
 * The tile that holds the WebGL canvas is transparent, so before the first
 * painted frame (and whenever WebGL or the .glb fails) the card used to show a
 * bare empty box. This draws the same robot in his palette so the slot always
 * reads as an illustration, with no emoji-font dependency.
 */
export const RobotGlyph: React.FC<{ className?: string }> = ({ className = '' }) => (
  <svg
    viewBox="0 0 72 88"
    role="presentation"
    aria-hidden="true"
    focusable="false"
    className={className}
  >
    {/* antennae */}
    <rect x="24" y="2" width="4" height="9" rx="2" fill="#007472" />
    <rect x="44" y="2" width="4" height="9" rx="2" fill="#007472" />
    {/* head */}
    <rect x="10" y="10" width="52" height="32" rx="14" fill="#2AC3BB" />
    <rect x="16" y="18" width="40" height="16" rx="8" fill="#031717" />
    <circle cx="28" cy="26" r="3.2" fill="#9BF0EA" />
    <circle cx="44" cy="26" r="3.2" fill="#9BF0EA" />
    {/* neck */}
    <rect x="32" y="42" width="8" height="5" rx="2" fill="#007472" />
    {/* body */}
    <rect x="14" y="46" width="44" height="30" rx="10" fill="#2AC3BB" />
    <rect x="28" y="54" width="16" height="12" rx="4" fill="#031717" />
    <circle cx="36" cy="60" r="3" fill="#EE8361" />
    {/* arms */}
    <rect x="4" y="48" width="8" height="22" rx="4" fill="#007472" />
    <rect x="60" y="48" width="8" height="22" rx="4" fill="#007472" />
    {/* feet */}
    <rect x="20" y="78" width="12" height="6" rx="3" fill="#007472" />
    <rect x="40" y="78" width="12" height="6" rx="3" fill="#007472" />
  </svg>
);

export default RobotGlyph;
