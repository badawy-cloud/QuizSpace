import React, { useCallback, useState, useEffect, useRef } from 'react';
import gsap from 'gsap';
import { ArrowLeft, RefreshCw, ShoppingBag } from 'lucide-react';
import { QuizSpacePointsToken, QuizSpaceCoinsToken, QuizSpaceXpToken } from '../brand/QuizSpaceTokens';
import { Cosmo3DGuide } from '../cosmo/Cosmo3DGuide';
import { DailySpinWheel } from '../games/DailySpinWheel';
import { SecretWordGame } from '../games/SecretWordGame';
import { CosmicMatchGame } from '../games/CosmicMatchGame';
import { WordHunterGame } from '../games/WordHunterGame';
import {
  CosmicMatchLogo,
  LeaderboardLogo,
  SecretWordLogo,
  SpinWheelLogo,
  WordHunterLogo,
} from '../games/GameLogos';
import { Odometer } from '../games/shared';
import '../games/games.css';
import { VipLeaderboardPodium } from './VipLeaderboardPodium';
import { LevelProgressRail } from './LevelProgressRail';
import { getRewardsSummary, getUserProfileStats } from '../../lib/db';
import { cachedSecretWordProgress, prefetchSecretWordProgress } from '../../lib/secretWordProgress';
import { playerStatsFromUserStats, PLAYER_STATS_UPDATED } from '../../lib/playerStats';
import { RewardsSummary } from '../../types';

export type ArcadeRoom = 'lobby' | 'spin' | 'secret' | 'memory' | 'hunter' | 'leaderboard';

interface ArcadeHubProps {
  userId: string;
  onOpenStore?: () => void;
  initialRoom?: ArcadeRoom;
}

/**
 * ردهة الألعاب: ورق وحبر ونحاس.
 *
 * The lobby is printed on the games family's paper sheet in both themes.
 * Every station card carries its game's drawn logo, one line of description,
 * only the progress that is honestly known (the secret-word ladder from the
 * account read, the hunter's local best), a reward hint and one big
 * «ابدأ اللعب». The HUD and the Cosmo guide keep their old wiring; only
 * their surfaces changed.
 */
export const ArcadeHub: React.FC<ArcadeHubProps> = ({
  userId,
  onOpenStore,
  initialRoom = 'lobby',
}) => {
  const [currentRoom, setCurrentRoom] = useState<ArcadeRoom>(initialRoom);
  const [summary, setSummary] = useState<RewardsSummary | null>(null);
  // null means "not known yet". It is never 0: a read that failed has to look different from a
  // balance that really is zero, or the HUD prints a number nobody measured.
  const [userCoins, setUserCoins] = useState<number | null>(null);
  const [userPoints, setUserPoints] = useState<number | null>(null);
  const [userLevel, setUserLevel] = useState<number | null>(null);
  const [statsFailed, setStatsFailed] = useState(false);
  // Until the first read settles the pills show a skeleton, not a dash: a dash reads as
  // "this account has nothing", and a member watching it for twenty seconds believes it.
  const [statsSettled, setStatsSettled] = useState(false);
  const [statsAttempt, setStatsAttempt] = useState(0);
  // null = still checking; the lobby must never advertise the gift as available
  // before the reward summary says so.
  const [isDailyClaimed, setIsDailyClaimed] = useState<boolean | null>(null);
  const roomContainerRef = useRef<HTMLDivElement>(null);

  // The three pills come from one read: the same profile row the profile page and the board use.
  // The reward summary is still fetched, but only for the chest and the challenge panels, so a
  // failure there can no longer zero the HUD. When the read fails the pills show a dash and a
  // retry instead of Lv.1 / 0 / 0, which is what a signed-in visitor saw for a whole session
  // after one request came back empty.
  const refreshBalances = useCallback(() => {
    if (!userId) return;
    let cancelled = false;
    void Promise.allSettled([getUserProfileStats(userId), getRewardsSummary(userId)]).then(([profileResult, summaryResult]) => {
      if (cancelled) return;
      const stats = profileResult.status === 'fulfilled' ? profileResult.value : null;
      const sum = summaryResult.status === 'fulfilled' ? summaryResult.value : null;
      // A read that came back without the three numbers is not a balance of zero. The profile row
      // can answer for the name and the avatar while the balances it carries are missing, and a HUD
      // that prints 0 there is showing a number nobody measured (live: Lv.1 / 0 / 0 on an account
      // holding 2,009 points and 260 coins). Those three stay unknown until a read actually carries
      // them, and the retry appears meanwhile.
      const known = Boolean(stats) && !stats?.loadFailed;
      const carriesBalances = typeof stats?.points === 'number' && typeof stats?.coins === 'number';
      if (known && stats && carriesBalances) {
        const canonical = playerStatsFromUserStats(stats);
        if (canonical) {
          setUserPoints(canonical.points);
          setUserCoins(canonical.coins);
          setUserLevel(canonical.level);
        }
      }
      setStatsFailed(!known || !carriesBalances);
      setStatsSettled(true);
      if (sum && !sum.loadFailed) {
        setSummary(sum);
        setIsDailyClaimed(Boolean(sum.dailyGift?.claimed));
      }
    });
    return () => {
      cancelled = true;
    };
  }, [userId]);

  useEffect(() => refreshBalances(), [refreshBalances, statsAttempt]);

  // The ladder read starts here, not when the room opens: it does not depend on the
  // profile, and the hub is mounted before the member reaches the game.
  useEffect(() => {
    if (userId) void prefetchSecretWordProgress();
  }, [userId]);

  // A game, the chest or the store changed the balance: read it again instead of keeping a
  // number this HUD can no longer vouch for.
  useEffect(() => {
    const onUpdated = () => refreshBalances();
    window.addEventListener(PLAYER_STATS_UPDATED, onUpdated);
    return () => window.removeEventListener(PLAYER_STATS_UPDATED, onUpdated);
  }, [refreshBalances]);

  // Smooth GSAP Room Transition

  // The ladder read starts here, not when the room opens: it does not depend on the
  // profile, and the hub is mounted before the member reaches the game. What it
  // answers also feeds the secret-word card's progress line; until it answers,
  // the card prints no number it cannot vouch for.
  const [secretCleared, setSecretCleared] = useState<number | null>(
    () => cachedSecretWordProgress()?.cleared.length ?? null,
  );
  useEffect(() => {
    if (!userId) return;
    let live = true;
    void prefetchSecretWordProgress().then((progress) => {
      if (live && progress) setSecretCleared(progress.cleared.length);
    });
    return () => {
      live = false;
    };
  }, [userId]);

  // The hunter's best lives on this device; the card shows it only when a run
  // actually set one.
  const [hunterBest] = useState<number>(() => {
    try {
      return Math.max(0, Number(window.localStorage.getItem('qs_word_hunter_best')) || 0);
    } catch {
      return 0;
    }
  });

  // Room transition, origin-aware: the room grows from the card that opened
  // it, so the eye keeps the thread from lobby to game.
  const navigateToRoom = (newRoom: ArcadeRoom, origin?: HTMLElement | null) => {
    const container = roomContainerRef.current;
    if (!container) {
      setCurrentRoom(newRoom);
      return;
    }
    let transformOrigin = '50% 0%';
    if (origin) {
      const box = container.getBoundingClientRect();
      const card = origin.getBoundingClientRect();
      if (box.width > 0 && box.height > 0) {
        const x = ((card.left + card.width / 2 - box.left) / box.width) * 100;
        const y = ((card.top + card.height / 2 - box.top) / box.height) * 100;
        transformOrigin = `${Math.min(100, Math.max(0, x))}% ${Math.min(100, Math.max(0, y))}%`;
      }
    }
    gsap.to(container, {
      opacity: 0,
      y: -10,
      duration: 0.16,
      ease: 'power2.in',
      onComplete: () => {
        setCurrentRoom(newRoom);
        gsap.fromTo(
          container,
          { opacity: 0, y: 14, scale: 0.99, transformOrigin },
          { opacity: 1, y: 0, scale: 1, duration: 0.34, ease: 'power2.out', clearProps: 'transform,opacity' },
        );
      },
    });
  };


  const stations: Array<{
    room: ArcadeRoom;
    guide: string;
    logo: React.ReactNode;
    title: string;
    description: string;
    progress: string | null;
    reward: string;
    startLabel: string;
    wide?: boolean;
  }> = [
    {
      room: 'hunter',
      guide: 'games-hunter',
      logo: <WordHunterLogo size={60} />,
      title: 'صياد الكلمات',
      description: 'رتب الحروف المبعثرة وكون الكلمة من فئتها قبل ما الوقت يخلص، بثلاثة قلوب.',
      progress: hunterBest > 0 ? `أفضل نتيجة على جهازك: ${hunterBest}` : null,
      reward: 'عملات وخبرة ونجوم',
      startLabel: 'ابدأ اللعب',
    },
    {
      room: 'secret',
      guide: 'games-secret',
      logo: <SecretWordLogo size={60} />,
      title: 'كلمة السر',
      description: 'دور على كلمات المستوى في شبكة حروف بالشد، من غير وقت. ولما تلاقيها كلها تظهر الفزورة وتكون كلمة السر من حروفها.',
      progress: secretCleared !== null ? `خلصت ${secretCleared} من 30 مرحلة` : null,
      reward: 'عملات وخبرة ونجوم',
      startLabel: 'ابدأ اللعب',
    },
    {
      room: 'memory',
      guide: 'games-memory',
      logo: <CosmicMatchLogo size={60} />,
      title: 'الذاكرة الفضائية',
      description: 'طابق أزواج الميداليات الستة في 45 ثانية، وحافظ على الكومبو لمضاعفة المكافأة.',
      progress: null,
      reward: 'عملات وخبرة',
      startLabel: 'ابدأ اللعب',
    },
    {
      room: 'spin',
      guide: 'games-wheel',
      logo: <SpinWheelLogo size={60} />,
      title: 'عجلة الحظ',
      description: 'دور العجلة مرة كل يوم واربح عملات ونقاط خبرة.',
      progress: 'محاولة واحدة كل يوم',
      reward: 'جوائز متنوعة',
      startLabel: 'ابدأ اللعب',
    },
    {
      room: 'leaderboard',
      guide: 'games-leaderboard',
      logo: <LeaderboardLogo size={60} />,
      title: 'لوحة المتصدرين ومسار المستويات',
      description: 'استعرض ترتيبك بين أبطال المنصة، وافتح رتب النخبة ومكافآت كل مستوى حتى 100.',
      progress: null,
      reward: 'تحديث أسبوعي تلقائي',
      startLabel: 'عرض لوحة الصدارة والمسار',
      wide: true,
    },
  ];

  const backButton = (
    <button
      type="button"
      onClick={() => navigateToRoom('lobby')}
      className="qs-btn-ghost self-start"
    >
      <ArrowLeft className="h-4 w-4" />
      <span>العودة لردهة الألعاب</span>
    </button>
  );

  return (
    <div className="qs-games qs-paper w-full min-h-[700px] select-none overflow-clip rounded-3xl p-3 sm:p-5" style={{ border: '1px solid var(--qs-line-strong)' }}>
      {/* Top Arcade Player HUD Bar */}
      <div className="qs-card sticky top-0 z-30 mb-4 flex flex-wrap items-center justify-between gap-1.5 px-2.5 py-2 sm:mb-6 sm:gap-3 sm:px-4 sm:py-3">
        <div className="flex min-w-0 items-center gap-3">
          {currentRoom !== 'lobby' ? (
            <button
              type="button"
              onClick={() => navigateToRoom('lobby')}
              aria-label="الردهة الرئيسية"
              className="qs-btn-ghost"
            >
              <ArrowLeft className="h-4 w-4" />
              <span className="hidden sm:inline">الردهة الرئيسية</span>
            </button>
          ) : (
            <div data-guide="games-hub-head" className="hidden items-center gap-2 text-sm font-black sm:flex">
              <WordHunterLogo size={26} />
              <span>ردهة ألعاب ومكافآت QuizSpace</span>
            </div>
          )}
        </div>

        {/* Live Player Tokens & Currency */}
        <div data-guide="games-stats" className="flex min-w-0 flex-wrap items-center justify-end gap-1 sm:gap-2">
          <div className="qs-pill">
            <QuizSpaceXpToken className="h-3.5 w-3.5" />
            <span>
              Lv.
              {userLevel === null ? (
                statsSettled ? (
                  '—'
                ) : (
                  <span className="inline-block h-3 w-6 animate-pulse rounded bg-current opacity-30 align-middle" aria-hidden="true" />
                )
              ) : (
                userLevel
              )}
            </span>
          </div>
          <div className="qs-pill">
            <QuizSpacePointsToken className="h-3.5 w-3.5" />
            <span className="tabular-nums">
              {userPoints === null ? (
                statsSettled ? (
                  '—'
                ) : (
                  <span className="inline-block h-3 w-12 animate-pulse rounded bg-current opacity-30 align-middle" aria-hidden="true" />
                )
              ) : (
                <Odometer value={userPoints} />
              )}
            </span>
            <span className="hidden sm:inline">نقطة</span>
          </div>
          <div className="qs-pill">
            <QuizSpaceCoinsToken className="h-3.5 w-3.5" />
            <span className="tabular-nums">
              {userCoins === null ? (
                statsSettled ? (
                  '—'
                ) : (
                  <span className="inline-block h-3 w-12 animate-pulse rounded bg-current opacity-30 align-middle" aria-hidden="true" />
                )
              ) : (
                <Odometer value={userCoins} />
              )}
            </span>
            <span className="hidden sm:inline">عملة</span>
          </div>
          {statsFailed && (
            <button
              type="button"
              onClick={() => setStatsAttempt((n) => n + 1)}
              data-testid="games-stats-retry"
              title="تعذر قراءة رصيدك الآن"
              className="qs-btn-ghost"
            >
              <RefreshCw className="h-3.5 w-3.5" />
              <span>إعادة المحاولة</span>
            </button>
          )}
          {onOpenStore && (
            <button
              type="button"
              onClick={onOpenStore}
              aria-label="المتجر"
              className="qs-btn-ghost"
            >
              <ShoppingBag className="h-4 w-4" />
              <span className="hidden sm:inline">المتجر</span>
            </button>
          )}
        </div>
      </div>

      {/* Main Room Viewport (Dedicated Screen per Room) */}
      <div ref={roomContainerRef} className="w-full">
        {currentRoom === 'lobby' && (
          <div className="space-y-4 sm:space-y-6">
            {/* The games guide. Its button opens a game: the old gift-box room is gone
                from the hub, and the daily box lives on the home page. When the box is
                still waiting the robot says where it is instead of opening it here. */}
            <div data-guide="games-guide">
              <Cosmo3DGuide
                onNavigateToTarget={(target) => navigateToRoom(target)}
                targetRoom="secret"
                boxWaiting={isDailyClaimed === false}
              />
            </div>

            {/* Station cards: logo, one line, honest progress, one big start. */}
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
              {stations.map((station, index) => (
                <div
                  key={station.room}
                  onClick={(event) => navigateToRoom(station.room, event.currentTarget)}
                  data-guide={station.guide}
                  className={`qs-game-card qs-rise relative flex cursor-pointer flex-col justify-between overflow-hidden p-5 ${station.wide ? 'sm:col-span-2 lg:col-span-1' : ''}`}
                  style={{ '--qs-i': Math.min(index, 8) } as React.CSSProperties}
                >
                  <div className="flex items-start justify-between gap-3">
                    {station.logo}
                    <span className="qs-pill">{station.reward}</span>
                  </div>
                  <div className="mt-3 space-y-1.5">
                    <h3 className="text-xl font-black leading-tight">{station.title}</h3>
                    <p className="text-[13px] font-semibold leading-relaxed" style={{ color: 'var(--qs-ink-soft)' }}>
                      {station.description}
                    </p>
                    {station.progress && (
                      <p className="text-[12px] font-black" style={{ color: 'var(--qs-brass)' }}>
                        {station.progress}
                      </p>
                    )}
                  </div>
                  <button
                    type="button"
                    onClick={(event) => {
                      event.stopPropagation();
                      navigateToRoom(station.room, event.currentTarget.closest('[data-guide]') as HTMLElement | null);
                    }}
                    className="qs-btn-primary mt-5 w-full"
                  >
                    {station.startLabel}
                  </button>
                </div>
              ))}
            </div>
          </div>
        )}

        {currentRoom === 'hunter' && (
          <div className="relative mx-auto flex w-full max-w-3xl flex-col items-center gap-4 py-2">
            {backButton}
            <WordHunterGame
              userId={userId}
              onClose={() => navigateToRoom('lobby')}
              onComplete={() => refreshBalances()}
            />
          </div>
        )}

        {currentRoom === 'spin' && (
          <div className="relative mx-auto flex w-full max-w-3xl flex-col items-center gap-4 py-2">
            {backButton}
            <DailySpinWheel
              userId={userId}
              onClose={() => navigateToRoom('lobby')}
              onBalance={(next) => {
                setUserCoins(next.coins);
                setUserPoints(next.points);
                setUserLevel(next.level);
              }}
            />
          </div>
        )}

        {currentRoom === 'secret' && (
          <div className="relative mx-auto flex w-full max-w-4xl flex-col items-center gap-4 py-2">
            {backButton}
            <SecretWordGame
              userId={userId}
              onClose={() => navigateToRoom('lobby')}
              onComplete={() => refreshBalances()}
            />
          </div>
        )}

        {currentRoom === 'memory' && (
          <div className="relative mx-auto flex w-full max-w-4xl flex-col items-center gap-4 py-2">
            {backButton}
            <CosmicMatchGame
              userId={userId}
              onClose={() => navigateToRoom('lobby')}
              onComplete={() => refreshBalances()}
            />
          </div>
        )}

        {currentRoom === 'leaderboard' && (
          <div className="relative mx-auto w-full max-w-5xl space-y-6 py-2">
            {backButton}
            {summary ? (
              <div className="space-y-8">
                <LevelProgressRail
                  level={summary.level}
                  points={summary.points}
                  currentLevel={summary.currentLevel}
                  nextLevel={summary.nextLevel}
                  vipTier={summary.vipTier}
                  currentVip={summary.currentVip}
                  nextVip={summary.nextVip}
                />
                <VipLeaderboardPodium userId={userId} />
              </div>
            ) : (
              <p className="qs-card p-5 text-center text-sm font-bold">
                بنجهز لوحة الصدارة ومسار المستويات.
              </p>
            )}
          </div>
        )}
      </div>
    </div>
  );
};
