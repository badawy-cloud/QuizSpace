import React, { useMemo } from 'react';
import { createRoot } from 'react-dom/client';
import { SecretWordGame } from './components/games/SecretWordGame';
import { CosmicMatchGame } from './components/games/CosmicMatchGame';
import { DailySpinWheel } from './components/games/DailySpinWheel';
import { WordHunterGame } from './components/games/WordHunterGame';
import { ArcadeHub } from './components/rewards/ArcadeHub';
import { MysteryChestRoom } from './components/rewards/MysteryChestRoom';
import { buildSecretWordLevel } from './lib/secretWordGrid';
import './harness.css';

const params = new URLSearchParams(window.location.search);
const date = params.get('date') || '2026-12-09';
const levelIndex = Number(params.get('level') || 0);
const game = params.get('game') || 'secret';
const theme = params.get('theme') || 'dark';

// The site puts `.dark` on <html>; the harness does the same so a screenshot
// taken here shows the card on the theme the reader is actually using.
if (typeof document !== 'undefined') {
  document.documentElement.classList.toggle('dark', theme === 'dark');
}

const Harness = () => {
  const round = useMemo(() => buildSecretWordLevel(date, levelIndex), []);
  (window as unknown as Record<string, unknown>).__harnessRound = round;

  return (
    <div className={`min-h-screen w-full px-3 py-4 ${theme === 'dark' ? 'bg-[#0B1E17]' : 'bg-[#F7F0DF]'}`}>
      {game === 'room' ? (
        <MysteryChestRoom isDailyClaimed={false} onBackToLobby={() => {}} onRewardClaimed={() => {}} streakDays={3} />
      ) : game === 'hub' ? (
        <ArcadeHub userId="harness-player" onOpenStore={() => {}} />
      ) : game === 'cosmic' ? (
        <CosmicMatchGame userId="harness-player" onClose={() => {}} onComplete={() => {}} />
      ) : game === 'wheel' ? (
        <DailySpinWheel userId="harness-player" onClose={() => {}} />
      ) : game === 'hunter' ? (
        <WordHunterGame userId="harness-player" onClose={() => {}} />
      ) : (
        <SecretWordGame
          initialDate={date}
          levelIndex={levelIndex}
          userId="harness-player"
          onClose={() => {}}
          onComplete={() => {}}
        />
      )}
    </div>
  );
};

createRoot(document.getElementById('root')!).render(<Harness />);
