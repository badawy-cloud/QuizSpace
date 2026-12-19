import React from 'react';
import { createRoot } from 'react-dom/client';
import gsap from 'gsap';
import { DailyBoxWidget, type DailyBoxOpenPayload } from './components/rewards/DailyBoxWidget';
import { DailyBoxReveal } from './components/rewards/DailyBoxReveal';
import { QuizGiftBox } from './components/rewards/QuizGiftBox';
import './index.css';

const params = new URLSearchParams(window.location.search);
const theme = params.get('theme') === 'light' ? 'light' : 'dark';
const still = params.get('still') === '1';
const ready = params.get('state') !== 'locked';

if (typeof document !== 'undefined') {
  document.documentElement.classList.toggle('dark', theme === 'dark');
  if (still) {
    // The box is shot on its own, so the page must not paint a background behind it.
    const style = document.createElement('style');
    style.textContent = 'html.dark, html.dark body, html body, html, body { background: transparent !important; }';
    document.head.appendChild(style);
  }
}

/** A stand-in for the profile page the box floats over, so the dimming reads. */
const Page = () => {
  // The reveal is the app's to own now, so the harness owns it here the same way.
  const [boxReveal, setBoxReveal] = React.useState<DailyBoxOpenPayload | null>(null);
  return (
  <div className={theme === 'dark' ? 'min-h-screen bg-[#031717] text-[#FCF6EE]' : 'min-h-screen bg-[#f8fafc] text-[#0f172a]'}>
    <header className={`flex items-center justify-between border-b px-4 py-3 ${theme === 'dark' ? 'border-white/10 bg-[#072424]' : 'border-slate-200 bg-white'}`}>
      <span className="text-sm font-black">Quiz Space</span>
      <span className={`grid h-9 w-9 place-items-center rounded-full text-xs font-black ${theme === 'dark' ? 'bg-[#007472] text-[#FCF6EE]' : 'bg-[#007472] text-white'}`}>ي</span>
    </header>
    <main className="mx-auto w-full max-w-md space-y-3 px-3 py-4">
      <section className={`rounded-3xl border p-4 ${theme === 'dark' ? 'border-white/10 bg-[#072424]' : 'border-slate-200 bg-white'}`}>
        <div className="flex items-center gap-3">
          <span className="grid h-14 w-14 place-items-center rounded-2xl bg-[#007472] text-lg font-black text-[#FCF6EE]">ي</span>
          <div className="space-y-1">
            <p className="text-base font-black">يوسف بداوي</p>
            <p className={`text-xs font-semibold ${theme === 'dark' ? 'text-slate-400' : 'text-slate-500'}`}>المستوى 7 · ٤٨٠ عملة</p>
          </div>
        </div>
      </section>
      <section className="grid grid-cols-2 gap-3">
        {['اختباراتي', 'الأسئلة', 'مرات الحل', 'التقييم'].map((label, index) => (
          <div key={label} className={`rounded-2xl border p-3 ${theme === 'dark' ? 'border-white/10 bg-[#072424]' : 'border-slate-200 bg-white'}`}>
            <p className={`text-[11px] font-bold ${theme === 'dark' ? 'text-slate-400' : 'text-slate-500'}`}>{label}</p>
            <p className="text-lg font-black">{[12, 248, 96, '4.8'][index]}</p>
          </div>
        ))}
      </section>
      <section className={`space-y-2 rounded-3xl border p-4 ${theme === 'dark' ? 'border-white/10 bg-[#072424]' : 'border-slate-200 bg-white'}`}>
        <p className="text-sm font-black">أحدث الاختبارات</p>
        {['أساسيات بايثون — القوائم', 'الخلية ومكوناتها', 'قواعد اللغة العربية'].map((title) => (
          <div key={title} className={`rounded-2xl border px-3 py-2 text-xs font-bold ${theme === 'dark' ? 'border-white/10 bg-[#031717] text-slate-200' : 'border-slate-200 bg-slate-50 text-slate-700'}`}>
            {title}
          </div>
        ))}
      </section>
    </main>
    {new URLSearchParams(window.location.search).get('nobox') === '1' ? null : (
      <>
        <DailyBoxWidget userId="harness-player" revealOpen={Boolean(boxReveal)} onOpenReveal={setBoxReveal} />
        {boxReveal && (
          <DailyBoxReveal
            anchor={boxReveal.anchor}
            locked={boxReveal.locked}
            nextAt={boxReveal.nextAt}
            lang="ar"
            onClose={() => setBoxReveal(null)}
            onClaimed={() => {}}
          />
        )}
      </>
    )}
  </div>
  );
};

const Still = () => (
  <div className="grid h-screen w-screen place-items-center bg-transparent">
    <div style={{ width: 512, height: 512 }}>
      <QuizGiftBox open={false} label="box" still={<div />}>
        <div />
      </QuizGiftBox>
    </div>
  </div>
);

// Frames of the flight are taken by scrubbing the timeline instead of racing a timer.
(window as unknown as Record<string, unknown>).gsap = gsap;
// Software WebGL in this box draws at about one frame a second, and GSAP's lag smoothing treats
// a gap that long as a stall and only advances 33ms. The reveal is timed on the wall clock, so the
// harness turns that off; a phone never gets near the threshold.
gsap.ticker.lagSmoothing(0);

createRoot(document.getElementById('root')!).render(still ? <Still /> : <Page />);
void ready;
