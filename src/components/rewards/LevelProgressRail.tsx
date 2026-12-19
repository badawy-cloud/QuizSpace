import React, { useMemo } from 'react';
import { Crown, Star, TrendingUp, Zap } from 'lucide-react';
import { RewardLevel, VipTier } from '../../types';

export interface LevelProgressRailProps {
  level?: number;
  points?: number;
  currentLevel?: RewardLevel;
  nextLevel?: RewardLevel;
  vipTier?: string;
  currentVip?: VipTier;
  nextVip?: VipTier;
  lang?: 'ar' | 'en';
  /** True while the summary is still in flight: the rail shows placeholders, not a level. */
  loading?: boolean;
  /** True when the summary read failed: the rail shows a dash and says it could not read it. */
  failed?: boolean;
}

const tierConfig: Record<string, { labelAr: string; labelEn: string; color: string; border: string; bg: string }> = {
  bronze: {
    labelAr: 'برونزي',
    labelEn: 'Bronze',
    color: '#CD7F32',
    border: 'border-[#CD7F32]/50',
    bg: 'bg-[#CD7F32]/15',
  },
  silver: {
    labelAr: 'فضي',
    labelEn: 'Silver',
    color: '#C0C0C0',
    border: 'border-[#C0C0C0]/50',
    bg: 'bg-[#C0C0C0]/15',
  },
  gold: {
    labelAr: 'ذهبي',
    labelEn: 'Gold',
    color: '#FFD700',
    border: 'border-[#FFD700]/50',
    bg: 'bg-[#FFD700]/15',
  },
  platinum: {
    labelAr: 'بلاتيني',
    labelEn: 'Platinum',
    color: '#2AC3BB',
    border: 'border-[#2AC3BB]/50',
    bg: 'bg-[#2AC3BB]/15',
  },
};

/** A number this rail can format, whatever arrived: a missing or malformed value reads as 0. */
const toPoints = (value: number | null | undefined): number => {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
};

/** Some tier rows already carry VIP in their own name, so the label must not say it twice. */
const vipLabel = (name: string): string => (/^\s*vip\b/i.test(name) ? name : `VIP ${name}`);

export const LevelProgressRail: React.FC<LevelProgressRailProps> = ({
  level,
  points,
  currentLevel,
  nextLevel,
  vipTier = 'bronze',
  currentVip,
  nextVip,
  lang = 'ar',
  loading = false,
  failed = false,
}) => {
  const isAr = lang === 'ar';

  // A level and a points total the database has not answered yet are not a level 1 and a 0 of 0.
  // The rail used to print «المستوى 1», «وصلت إلى قمة المستويات!» and «0 / 0 نقطة (100%)» while the
  // read was in flight and then jump to the real level, which told a player they had topped out.
  const unknown = loading || failed;
  const skeleton = (className: string) => (
    <span
      className={`inline-block animate-pulse rounded-md bg-[#FCF6EE]/15 ${className}`}
      aria-hidden="true"
      data-testid="level-rail-loading"
    />
  );

  // This rail was the screen that showed an error card instead of itself: a caller passed
  // `currentPoints` where the rail reads `points`, so a formatter received undefined. Missing or
  // malformed numbers now read as 0 and the rail still renders, so a prop mistake cannot take a
  // whole page down again.
  const safeLevel = toPoints(level) || 1;
  const safePoints = toPoints(points);
  const nextLevelMinPoints =
    nextLevel && Number.isFinite(Number(nextLevel.minPoints)) ? Number(nextLevel.minPoints) : null;

  const tierInfo = tierConfig[String(vipTier).toLowerCase()] || tierConfig.bronze;
  const tierName = isAr ? currentVip?.nameAr || tierInfo.labelAr : currentVip?.name || tierInfo.labelEn;

  // Calculate percentage between currentLevel and nextLevel
  const levelProgress = useMemo(() => {
    if (nextLevelMinPoints === null) return 100;
    const start = toPoints(currentLevel?.minPoints);
    if (nextLevelMinPoints <= start) return 100;
    const pct = ((safePoints - start) / (nextLevelMinPoints - start)) * 100;
    return Math.min(100, Math.max(0, Math.round(pct)));
  }, [safePoints, currentLevel, nextLevelMinPoints]);

  const pointsToNextLevel = useMemo(
    () => (nextLevelMinPoints === null ? 0 : Math.max(0, nextLevelMinPoints - safePoints)),
    [safePoints, nextLevelMinPoints],
  );

  const nextVipMultiplier =
    nextVip && Number.isFinite(Number(nextVip.pointsMultiplier)) ? Number(nextVip.pointsMultiplier) : null;

  const levelName = isAr
    ? currentLevel?.nameAr || `المستوى ${safeLevel}`
    : currentLevel?.name || `Level ${safeLevel}`;

  return (
    <div
      data-testid="level-progress-rail"
      dir={isAr ? 'rtl' : 'ltr'}
      className="relative overflow-hidden rounded-3xl border border-[#2AC3BB]/30 bg-[#072424]/90 p-5 text-[#FCF6EE] shadow-[0_12px_35px_rgba(0,116,114,0.2)] backdrop-blur-xl"
    >
      {/* Background glow accents */}
      <div className="pointer-events-none absolute left-0 top-0 h-40 w-40 rounded-full bg-[#007472]/20 blur-2xl" />

      {/* Header: Level Badge & VIP Tier */}
      <div className="flex flex-wrap items-center justify-between gap-4">
        {/* Current Level Info */}
        <div className="flex items-center gap-3.5">
          <div className="relative flex h-14 w-14 shrink-0 items-center justify-center rounded-2xl bg-gradient-to-br from-[#007472] to-[#2AC3BB] text-xl font-black text-[#FCF6EE] shadow-[0_6px_20px_rgba(42,195,187,0.35)]">
            <span className="font-mono text-2xl">
              {loading ? skeleton('h-6 w-7') : failed ? '—' : safeLevel}
            </span>
            <div className="absolute -bottom-1 -right-1 flex h-5 w-5 items-center justify-center rounded-full bg-[#EE8361] text-[#072424]">
              <Star className="h-3 w-3" />
            </div>
          </div>
          <div>
            <div className="flex items-center gap-2">
 <span className="text-xs font-black uppercase text-[#2AC3BB]">
                {isAr ? 'مسار المكافآت' : 'Rewards ladder'}
              </span>
            </div>
            <h3 className="text-lg font-black text-[#FCF6EE] sm:text-xl">
              {loading
                ? skeleton('h-5 w-28')
                : failed
                  ? isAr
                    ? 'تعذر قراءة المستوى'
                    : 'Level unavailable'
                  : levelName}
            </h3>
            <p className="text-xs font-semibold text-[#8BAEAD]">
              {loading ? (
                skeleton('h-3 w-36')
              ) : failed ? (
                isAr ? 'تعذر قراءة الرصيد' : 'Balance could not be read'
              ) : nextLevelMinPoints !== null ? (
                isAr
                  ? `${pointsToNextLevel.toLocaleString('en-US')} نقطة للمستوى التالي`
                  : `${pointsToNextLevel.toLocaleString('en-US')} points to next level`
              ) : isAr ? (
                'وصلت إلى قمة المستويات!'
              ) : (
                'Max level reached!'
              )}
            </p>
          </div>
        </div>

        {/* VIP Tier Badge */}
        <div className={`flex items-center gap-3 rounded-2xl border ${tierInfo.border} ${tierInfo.bg} px-4 py-2.5 backdrop-blur-md`}>
          <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-white/10 text-amber-300">
            <Crown className="h-5 w-5" />
          </div>
          <div>
            <div className="flex items-center gap-1.5">
              <span className="text-xs font-black uppercase tracking-widest text-[#FBDFC7]">VIP TIER</span>
              {!unknown && currentVip?.pointsMultiplier ? (
                <span className="rounded-md bg-[#2AC3BB]/20 px-1.5 py-0.5 text-xs font-black text-[#2AC3BB]">
                  {currentVip.pointsMultiplier.toFixed(1)}x
                </span>
              ) : null}
            </div>
            <p className="text-sm font-black text-[#FCF6EE]">
              {loading ? skeleton('h-4 w-14') : failed ? '—' : tierName}
            </p>
          </div>
        </div>
      </div>

      {/* Progress Track */}
      <div className="mt-5">
        <div className="flex items-center justify-between text-xs font-bold text-[#8BAEAD] mb-2">
          <span className="flex items-center gap-1">
            <TrendingUp className="h-3.5 w-3.5 text-[#2AC3BB]" />
            {loading
              ? skeleton('h-3 w-28')
              : failed
                ? isAr
                  ? 'تقدم المستوى (—)'
                  : 'Level Progress (—)'
                : isAr
                  ? `تقدم المستوى (${levelProgress}%)`
                  : `Level Progress (${levelProgress}%)`}
          </span>
          <span className="font-mono text-[#FCF6EE]">
            {loading ? (
              skeleton('h-4 w-24')
            ) : failed ? (
              <span dir="ltr">— / —</span>
            ) : (
              <>
                <span dir="ltr">
                  {safePoints.toLocaleString('en-US')} / {(nextLevelMinPoints ?? safePoints).toLocaleString('en-US')}
                </span>{' '}
                {isAr ? 'نقطة' : 'pts'}
              </>
            )}
          </span>
        </div>

        {/* Outer Rail Track */}
        <div className="relative h-3 w-full overflow-hidden rounded-full bg-[#031717]/80 p-0.5 ring-1 ring-[#2AC3BB]/30">
          <div
            className="h-full rounded-full bg-[#EE8361] shadow-[0_0_12px_rgba(42,195,187,0.6)] transition-all duration-700 ease-out"
            style={{ width: `${unknown ? 0 : levelProgress}%` }}
          />
        </div>
      </div>

      {/* VIP Perks Bar if next VIP exists */}
      {nextVip && !unknown && (
        <div className="mt-3 flex items-center justify-between text-xs font-bold text-[#8BAEAD] border-t border-[#2AC3BB]/10 pt-2.5">
          <span className="flex items-center gap-1.5 text-[#FBDFC7]">
            <Zap className="h-3.5 w-3.5 text-[#EE8361]" />
            {isAr
              ? `المستوى القادم: ${vipLabel(nextVip.nameAr || nextVip.name)}${nextVipMultiplier === null ? '' : ` (مضاعف ${nextVipMultiplier}x)`}`
              : `Next Tier: ${vipLabel(nextVip.name)}${nextVipMultiplier === null ? '' : ` (${nextVipMultiplier}x multiplier)`}`}
          </span>
          <span className="font-mono text-[#2AC3BB]">
            {Math.max(0, toPoints(nextVip.minPoints) - safePoints).toLocaleString('en-US')} {isAr ? 'نقطة متبقية' : 'points needed'}
          </span>
        </div>
      )}
    </div>
  );
};

export default LevelProgressRail;
