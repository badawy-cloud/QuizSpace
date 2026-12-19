import React, { useMemo, useState } from 'react';
import { CheckCircle2, Lock, MapPin } from 'lucide-react';
import { DIVISIONS, getUserLevelInfo, getAll100Levels } from '../lib/levelingSystem';
import ArtClip from './ArtClip';
import { DIVISION_ART, artBg, levelPosterUrl, levelStickerUrl, levelVideoUrl } from '../lib/levelArt';

interface LevelQuestMapProps {
  userXp: number;
  lang?: 'ar' | 'en';
}

const ROW_H = 132;

/** Whiteboard-style levels map: 10 stations (one per division), each with its own poster, clip and sticker. */
export default function LevelQuestMap({ userXp, lang = 'ar' }: LevelQuestMapProps) {
  const isAr = lang === 'ar';
  const info = getUserLevelInfo(userXp);
  const userLevel = info.level;
  const currentDivision = info.division.division;
  const [selected, setSelected] = useState<number>(currentDivision);
  const unlocks = useMemo(() => getAll100Levels(), []);

  // Top of the map is the summit: render division 10 first, 1 at the bottom.
  const rows = useMemo(() => [...DIVISIONS].reverse(), []);
  const total = rows.length;
  const pointX = (index: number) => (index % 2 === 0 ? 70 : 30);
  const path = rows
    .map((_, i) => {
      const x = pointX(i);
      const y = i * ROW_H + ROW_H / 2;
      if (i === 0) return `M ${x} ${y}`;
      const px = pointX(i - 1);
      const py = (i - 1) * ROW_H + ROW_H / 2;
      return `C ${px} ${py + ROW_H * 0.55}, ${x} ${y - ROW_H * 0.55}, ${x} ${y}`;
    })
    .join(' ');

  const div = DIVISIONS.find((d) => d.division === selected) ?? DIVISIONS[0];
  const art = DIVISION_ART.find((a) => a.division === selected) ?? DIVISION_ART[0];
  const divUnlocked = userLevel >= div.minLevel;
  const divDone = userLevel > div.maxLevel;
  const divProgress = divDone ? 100 : divUnlocked ? Math.round(((userLevel - div.minLevel + 1) / (div.maxLevel - div.minLevel + 1)) * 100) : 0;
  const keyUnlocks = unlocks.filter((u) => u.level >= div.minLevel && u.level <= div.maxLevel && u.category !== 'perk' && u.category !== 'coins').slice(0, 4);

  return (
    <div className="flex w-full flex-col gap-4" dir={isAr ? 'rtl' : 'ltr'}>
      <div className="flex items-center gap-3 rounded-2xl border border-[#2AC3BB]/30 bg-slate-900/90 p-3 text-white shadow-lg sm:p-4">
        <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-gradient-to-br from-[#007472] to-[#2AC3BB] text-sm font-black shadow-sm">Lv.{userLevel}</div>
        <div className="min-w-0">
          <p className="truncate text-sm font-black">{isAr ? info.division.titleAr : info.division.titleEn}</p>
          <p className="text-xs text-slate-300">{userXp.toLocaleString('en-US')} XP • {isAr ? 'اضغط على أي محطة لعرض البوستر والمكافآت' : 'Tap a station to see its poster and rewards'}</p>
        </div>
      </div>

      <div className="grid gap-4 md:grid-cols-[minmax(0,1fr)_minmax(0,340px)]">
        {/* Selected station: poster, clip, rewards */}
        <aside style={{ background: artBg(`level-${selected}`) }} className="order-first overflow-hidden rounded-3xl text-white shadow-xl md:order-last md:sticky md:top-2 md:self-start">
          <div className="relative mx-auto aspect-[4/5] w-full max-w-[340px] overflow-hidden">
            <ArtClip poster={levelPosterUrl(selected)} video={levelVideoUrl(selected)} bg={artBg(`level-${selected}`)} className="absolute inset-0" />
            <div className="absolute inset-x-0 bottom-0 p-4 pt-16 text-white">
              <span className="inline-block rounded-full bg-white/20 px-2.5 py-0.5 text-[11px] font-black backdrop-blur">
                {isAr ? `المستويات ${div.minLevel} - ${div.maxLevel}` : `Levels ${div.minLevel} - ${div.maxLevel}`}
              </span>
              <h4 className="mt-1 text-lg font-black leading-tight">{isAr ? art.placeAr : art.placeEn}</h4>
              <p className="text-xs font-bold text-white/85">{isAr ? div.titleAr : div.titleEn}</p>
            </div>
            <img src={levelStickerUrl(art.sticker)} alt="" loading="lazy" decoding="async" className="absolute end-3 top-3 h-14 w-14 rotate-6 drop-shadow-lg" />
          </div>
          <div className="space-y-3 p-4">
            <p className="text-sm font-bold">{isAr ? art.ideaAr : art.ideaEn}</p>
            <div>
              <div className="mb-1 flex items-center justify-between text-[11px] font-black">
                <span>{divDone ? (isAr ? 'مكتملة' : 'Completed') : divUnlocked ? (isAr ? 'أنت هنا' : 'You are here') : (isAr ? `يبدأ عند ليفل ${div.minLevel}` : `Starts at Lv.${div.minLevel}`)}</span>
                <span>{divProgress}%</span>
              </div>
              <div className="h-2 overflow-hidden rounded-full bg-white/20">
                <div className="h-full rounded-full bg-gradient-to-r from-[#007472] to-[#2AC3BB]" style={{ width: `${divProgress}%` }} />
              </div>
            </div>
            {keyUnlocks.length > 0 && (
              <ul className="space-y-1.5">
                {keyUnlocks.map((u) => (
                  <li key={u.level} className="flex items-start gap-2 text-xs">
                    <span className={`mt-0.5 shrink-0 rounded-md px-1.5 py-0.5 font-mono font-black ${userLevel >= u.level ? 'bg-emerald-400/25 text-emerald-100' : 'bg-white/15 text-white/70'}`}>{u.level}</span>
                    <span className="font-bold">{isAr ? u.titleAr : u.titleEn}</span>
                  </li>
                ))}
              </ul>
            )}
          </div>
        </aside>

        {/* Winding path with stations */}
        <div className="relative overflow-hidden rounded-3xl border-2 border-dashed border-[#2AC3BB]/40 bg-[#FCF6EE] dark:bg-[#0a2c2c]" style={{ height: total * ROW_H }}>
          <div className="pointer-events-none absolute inset-0 opacity-60" style={{ backgroundImage: 'radial-gradient(circle, rgba(0,116,114,0.18) 1.5px, transparent 1.6px)', backgroundSize: '22px 22px' }} />
          <svg className="pointer-events-none absolute inset-0 h-full w-full" viewBox={`0 0 100 ${total * ROW_H}`} preserveAspectRatio="none" aria-hidden="true">
            <path d={path} fill="none" stroke="#2AC3BB" strokeOpacity="0.7" strokeWidth="5" strokeLinecap="round" strokeDasharray="1 11" vectorEffect="non-scaling-stroke" />
          </svg>
          {rows.map((d, i) => {
            const a = DIVISION_ART.find((x) => x.division === d.division)!;
            const unlocked = userLevel >= d.minLevel;
            const done = userLevel > d.maxLevel;
            const here = d.division === currentDivision;
            const active = d.division === selected;
            const left = pointX(i);
            return (
              <button
                key={d.division}
                type="button"
                onClick={() => setSelected(d.division)}
                aria-pressed={active}
                aria-label={isAr ? a.placeAr : a.placeEn}
                className="absolute flex w-[44%] -translate-x-1/2 -translate-y-1/2 cursor-pointer flex-col items-center gap-1 text-center outline-none"
                style={{ left: `${left}%`, top: i * ROW_H + ROW_H / 2 }}
              >
                <span
                  className={`relative flex h-[68px] w-[68px] items-center justify-center rounded-full border-4 shadow-lg transition-transform sm:h-[76px] sm:w-[76px] ${
                    active ? 'scale-110 border-amber-400 ring-4 ring-amber-300/50' : here ? 'border-[#EE8361] ring-4 ring-[#EE8361]/30' : unlocked ? 'border-[#2AC3BB]' : 'border-slate-300 dark:border-slate-600'
                  } bg-white dark:bg-[#0f3a3a]`}
                >
                  {here && <span className="absolute -inset-1 animate-ping rounded-full bg-[#EE8361]/30" />}
                  <img src={levelStickerUrl(a.sticker)} alt="" loading="lazy" decoding="async" className={`relative h-11 w-11 sm:h-12 sm:w-12 ${unlocked ? '' : 'opacity-40 grayscale'}`} />
                  <span className="absolute -bottom-1.5 -end-1.5 flex h-6 w-6 items-center justify-center rounded-full bg-slate-900 text-white shadow">
                    {done ? <CheckCircle2 className="h-4 w-4 text-emerald-400" /> : here ? <MapPin className="h-3.5 w-3.5 text-[#EE8361]" /> : unlocked ? <CheckCircle2 className="h-4 w-4 text-[#2AC3BB]" /> : <Lock className="h-3 w-3 text-slate-400" />}
                  </span>
                </span>
                <span className="rounded-full bg-slate-900/85 px-2 py-0.5 text-[10px] font-black text-white">Lv.{d.minLevel}-{d.maxLevel}</span>
                <span className="line-clamp-1 text-[11px] font-black text-slate-800 dark:text-[#FCF6EE] sm:text-xs">{isAr ? a.placeAr : a.placeEn}</span>
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
}
