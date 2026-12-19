import React from 'react';
import ArtClip from './ArtClip';
import { DIVISIONS } from '../lib/levelingSystem';
import { DIVISION_ART, artBg, levelPosterUrl, levelStickerUrl, levelVideoUrl } from '../lib/levelArt';

/** Poster rail for the 10 level divisions with one featured looping clip. RTL friendly. */
export default function LevelsJourneyShowcase({ lang, displayFont = '' }: { lang: 'ar' | 'en'; displayFont?: string }) {
  const isAr = lang === 'ar';
  const [active, setActive] = React.useState(1);
  const art = DIVISION_ART.find((a) => a.division === active)!;
  const div = DIVISIONS.find((d) => d.division === active)!;

  return (
    <section className="mx-auto max-w-6xl px-4 py-12 sm:px-6 sm:py-16 lg:px-8" data-reveal dir={isAr ? 'rtl' : 'ltr'}>
      <div className="mb-6 text-center md:text-start">
        <div className="mb-2 inline-flex items-center gap-2 text-xs font-black text-[#EE8361]">
          <img src={levelStickerUrl('1F9ED')} alt="" className="h-4 w-4" />
          <span>{isAr ? 'خريطة المستويات' : 'Levels map'}</span>
        </div>
        <h2 className={`${displayFont} text-2xl font-black tracking-tight text-slate-900 dark:text-[#FCF6EE] sm:text-3xl`}>
          {isAr ? '100 مستوى، 10 محطات، وكل محطة لها بوستر.' : '100 levels, 10 stations, one poster each.'}
        </h2>
        <p className="mt-2 text-xs font-medium leading-relaxed text-slate-600 dark:text-slate-400 sm:text-sm">
          {isAr ? 'كل ما تتقدم تفتح محطة جديدة بإطارات وألقاب ومكافآت. اختار محطة وشوفها.' : 'Each station unlocks new frames, titles and rewards. Pick one to preview it.'}
        </p>
      </div>

      <div className="grid items-center gap-6 md:grid-cols-[minmax(0,320px)_minmax(0,1fr)]">
        <div className="relative mx-auto aspect-[4/5] w-full max-w-[320px] overflow-hidden rounded-3xl shadow-2xl">
          <ArtClip poster={levelPosterUrl(active)} video={levelVideoUrl(active)} bg={artBg(`level-${active}`)} className="absolute inset-0" />
          <div className="absolute inset-x-0 bottom-0 p-4 pt-14 text-white">
            <span className="rounded-full bg-white/20 px-2.5 py-0.5 text-[11px] font-black backdrop-blur">
              {isAr ? `المستويات ${div.minLevel} - ${div.maxLevel}` : `Levels ${div.minLevel} - ${div.maxLevel}`}
            </span>
            <h3 className="mt-1 text-lg font-black">{isAr ? art.placeAr : art.placeEn}</h3>
            <p className="text-xs font-bold text-white/85">{isAr ? art.ideaAr : art.ideaEn}</p>
          </div>
        </div>

        <div className="-mx-4 flex snap-x gap-3 overflow-x-auto px-4 pb-3 md:mx-0 md:grid md:grid-cols-5 md:overflow-visible md:px-0" style={{ scrollbarWidth: 'none' }}>
          {DIVISION_ART.map((a) => (
            <button
              key={a.division}
              type="button"
              onClick={() => setActive(a.division)}
              aria-pressed={active === a.division}
              className={`group relative w-28 shrink-0 snap-start cursor-pointer overflow-hidden rounded-2xl border-2 text-white transition md:w-auto ${active === a.division ? 'border-amber-400 ring-4 ring-amber-300/40' : 'border-transparent hover:border-[#2AC3BB]'}`}
            >
              <img src={levelPosterUrl(a.division)} alt="" loading="lazy" className="aspect-[4/5] w-full object-cover" />
              <span className="absolute inset-x-0 bottom-0 bg-gradient-to-t from-black/75 to-transparent px-2 pb-1.5 pt-6 text-center text-[11px] font-black">{isAr ? a.placeAr : a.placeEn}</span>
            </button>
          ))}
        </div>
      </div>
    </section>
  );
}
