import React from 'react';
import {
  ArrowLeft,
  ChevronLeft,
  Mail,
  MessageCircle,
  Phone,
} from 'lucide-react';
import { MainLogo } from '../components/MainLogo';
import BlurText from '../components/reactbits/BlurText';
import DecryptedText from '../components/reactbits/DecryptedText';
import GradientText from '../components/reactbits/GradientText';
import LogoLoop from '../components/reactbits/LogoLoop';
import MagneticButton from '../components/reactbits/MagneticButton';
import CircularText from '../components/reactbits/CircularText';
import LevelsJourneyShowcase from '../components/LevelsJourneyShowcase';
import { usePrefersReducedMotion } from '../hooks/usePrefersReducedMotion';
import { lazyWithChunkRecovery } from '../lib/lazyChunk';

// The signup landing page is what a logged-out visitor gets first, so its own weight is the first
// thing anyone pays for. The three React Bits pieces it needs are separate chunks:
//
//   Galaxy      the starfield behind the hero. Mounted after the first paint is on screen (idle
//               callback), so the statement and the button are readable before any shader work.
//   ScrollStack the feature cards, only fetched once the showcase is within 700px of the viewport.
//   PixelCard   lives inside that same showcase chunk.
//
// Nothing here is in the entry bundle, and a visitor who bounces from the hero never downloads the
// showcase code at all.
// Both loads go through lazyWithChunkRecovery like every other component-level lazy load in the app:
// a deploy replaces the hashed asset set, and a tab left open across one would otherwise ask for a
// chunk that no longer exists and sit on the error card instead of reloading into the new build.
const LazyGalaxy = lazyWithChunkRecovery(() => import('../components/reactbits/Galaxy'), 'landing-galaxy-field');
const LazyGuestShowcaseStack = lazyWithChunkRecovery(
  () => import('../components/landing/GuestShowcaseStack'),
  'landing-feature-stack',
);

interface GuestLandingPageProps {
  lang: 'ar' | 'en';
  onLogin: () => void;
  onExplore: () => void;
  onSupport: () => void;
}

const productAsset = (path: string) => `${import.meta.env.BASE_URL}${path.replace(/^\//, '')}`;
const sticker = (code: string) => productAsset(`/whiteboard/stickers/${code}.svg`);

const ORBIT_OUTER = ['1F3C6', '1F9E0', '26A1', '1F4DA', '2728', '1F3AF'];
const ORBIT_INNER = ['1F525', '2B50', '1F9EA'];

function useIsDark(): boolean {
  const [dark, setDark] = React.useState(() => document.documentElement.classList.contains('dark'));
  React.useEffect(() => {
    const obs = new MutationObserver(() => setDark(document.documentElement.classList.contains('dark')));
    obs.observe(document.documentElement, { attributes: true, attributeFilter: ['class'] });
    return () => obs.disconnect();
  }, []);
  return dark;
}

function useNarrowViewport(): boolean {
  const [narrow, setNarrow] = React.useState(
    () => typeof window !== 'undefined' && window.matchMedia('(max-width: 640px)').matches,
  );
  React.useEffect(() => {
    if (typeof window.matchMedia !== 'function') return;
    const media = window.matchMedia('(max-width: 640px)');
    const onChange = () => setNarrow(media.matches);
    media.addEventListener?.('change', onChange);
    return () => media.removeEventListener?.('change', onChange);
  }, []);
  return narrow;
}

function NumberTicker({ value, suffix = '' }: { value: number; suffix?: string }) {
  const [n, setN] = React.useState(0);
  const ref = React.useRef<HTMLSpanElement>(null);
  React.useEffect(() => {
    const el = ref.current; if (!el) return undefined;
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) { setN(value); return undefined; }
    let raf = 0; let started = false;
    const io = new IntersectionObserver((es) => {
      if (!es.some((e) => e.isIntersecting) || started) return; started = true; io.disconnect();
      const t0 = performance.now();
      const tick = (t: number) => { const k = Math.min(1, (t - t0) / 1100); setN(Math.round(value * (1 - Math.pow(1 - k, 3)))); if (k < 1) raf = requestAnimationFrame(tick); };
      raf = requestAnimationFrame(tick);
    }, { threshold: 0.4 });
    io.observe(el); return () => { io.disconnect(); cancelAnimationFrame(raf); };
  }, [value]);
  return <span ref={ref} className="wb-ticker">{n.toLocaleString('en-US')}{suffix}</span>;
}

async function celebrate() {
  if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  try { const m = await import('canvas-confetti'); m.default({ particleCount: 90, spread: 75, origin: { y: 0.7 }, colors: ['#c8f169', '#8b5cf6', '#4f7cff', '#ff7ac6'] }); } catch { /* decorative only */ }
}

export default function GuestLandingPage({ lang, onLogin, onExplore }: GuestLandingPageProps) {
  const isAr = lang === 'ar';
  const isDark = useIsDark();
  const narrow = useNarrowViewport();
  const reducedMotion = usePrefersReducedMotion();
  const rootRef = React.useRef<HTMLElement>(null);
  const showcaseRef = React.useRef<HTMLDivElement>(null);
  const [fieldReady, setFieldReady] = React.useState(false);
  const [showcaseReady, setShowcaseReady] = React.useState(false);

  // The field is the page's own background, so it waits for the first paint to be on screen and
  // then loads in an idle slot: it is never on the critical path of the first view. Under reduced
  // motion it is not mounted at all and the page keeps its plain surface.
  React.useEffect(() => {
    if (reducedMotion) return;
    const w = window as Window & {
      requestIdleCallback?: (cb: () => void, opts?: { timeout: number }) => number;
      cancelIdleCallback?: (id: number) => void;
    };
    if (typeof w.requestIdleCallback === 'function') {
      const id = w.requestIdleCallback(() => setFieldReady(true), { timeout: 2500 });
      return () => w.cancelIdleCallback?.(id);
    }
    const timer = window.setTimeout(() => setFieldReady(true), 900);
    return () => window.clearTimeout(timer);
  }, [reducedMotion]);

  // The showcase is two screens below the fold; fetch it when it is about to be reached.
  React.useEffect(() => {
    const el = showcaseRef.current;
    if (!el || typeof IntersectionObserver !== 'function') {
      setShowcaseReady(true);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((entry) => entry.isIntersecting)) {
          setShowcaseReady(true);
          observer.disconnect();
        }
      },
      { rootMargin: '700px 0px' },
    );
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  // Scroll reveal: a marked block rises and fades in once, the first time it comes into view. A
  // scroll sweep adds the class and CSS runs the transition, so the reveal always reaches full
  // strength: a block already on screen at mount, a fast jump past it, or a resize all reveal it. The
  // previous version was a scroll-linked GSAP tween and it could stop half-way, leaving a card faded.
  React.useLayoutEffect(() => {
    const root = rootRef.current;
    if (!root) return undefined;
    const nodes = Array.from(root.querySelectorAll<HTMLElement>('[data-reveal]'));
    if (!nodes.length) return undefined;
    if (reducedMotion) {
      nodes.forEach((el) => el.classList.add('is-revealed'));
      return undefined;
    }
    let frame = 0;
    const sweep = () => {
      frame = 0;
      const limit = window.innerHeight * 0.94;
      nodes.forEach((el) => {
        if (el.classList.contains('is-revealed')) return;
        if (el.getBoundingClientRect().top < limit) el.classList.add('is-revealed');
      });
    };
    const schedule = () => {
      if (!frame) frame = window.requestAnimationFrame(sweep);
    };
    sweep();
    window.addEventListener('scroll', schedule, { passive: true });
    window.addEventListener('resize', schedule);
    return () => {
      if (frame) window.cancelAnimationFrame(frame);
      window.removeEventListener('scroll', schedule);
      window.removeEventListener('resize', schedule);
    };
  }, [reducedMotion]);

  const displayFont = isAr ? 'gl2-display-ar' : 'gl2-display-en';
  const headline = isAr ? 'تعلّم. نافس. تصدّر المدار.' : 'Learn. Compete. Own your orbit.';
  const eyebrow = isAr ? 'مساحة منظمة للتعلم والاختبارات والتقدم' : 'A focused home for learning, quizzes, and progress';
  const primaryLabel = isAr ? 'أنشئ حسابك مجاناً' : 'Create a free account';
  const secondaryLabel = isAr ? 'استكشف الاختبارات' : 'Explore quizzes';
  const kicker = isAr ? 'ميزة داخل المنصة' : 'In-product feature';

  const highlights = [
    {
      title: isAr ? 'الرئيسية والمتابعة اليومية' : 'Home and Daily Progress',
      description: isAr
        ? 'تابع اختباراتك، اكتشف المحتوى الجديد، وابدأ يومك من لوحة واحدة واضحة ومباشرة على الشاشة.'
        : 'Follow your quizzes, discover fresh content, and start from one fluid dashboard directly on the canvas.',
      image: productAsset('/showcase/landing-card-home-c7cdfe.webp'),
      imageAlt: isAr ? 'لقطة من الصفحة الرئيسية داخل المنصة' : 'Screenshot of the signed-in home page',
      stickerCode: '1F4BB',
    },
    {
      title: isAr ? 'إنشاء اختبارات منظمة' : 'Structured Quiz Creation',
      description: isAr
        ? 'حوّل أفكارك ومصادرك إلى اختبارات جاهزة للمشاركة مع الطلاب في خطوات واضحة.'
        : 'Turn ideas and sources into share-ready student quizzes through clear steps.',
      image: productAsset('/showcase/landing-card-studio-0c364f.webp'),
      imageAlt: isAr ? 'لقطة من استوديو إنشاء الاختبارات داخل المنصة' : 'Screenshot of the quiz creation studio',
      stickerCode: '1F4DA',
    },
    {
      title: isAr ? 'التحديات اليومية' : 'Daily Challenges',
      description: isAr
        ? 'ادخل تحديات منظمة تساعدك على الحفاظ على الاستمرارية والعودة للتعلم كل يوم.'
        : 'Join structured challenges that help you stay consistent and return to learning every day.',
      image: productAsset('/showcase/landing-card-daily-14b57a.webp'),
      imageAlt: isAr ? 'لقطة من التحدي اليومي داخل المنصة' : 'Screenshot of the in-app daily challenge',
      stickerCode: '1F3AF',
    },
    {
      title: isAr ? 'الجوائز والتخصيص' : 'Rewards and Personalization',
      description: isAr
        ? 'اجمع نقاطك، فعّل مكافآتك، وخصص حسابك بعناصر تُظهر إنجازاتك.'
        : 'Collect points, unlock rewards, and personalize your account with achievement-based items.',
      image: productAsset('/showcase/landing-card-rewards-24a55e.webp'),
      imageAlt: isAr ? 'لقطة من مركز الألعاب والمكافآت داخل المنصة' : 'Screenshot of the games and rewards hub',
      stickerCode: '1F3C6',
    },
  ].map((item) => ({
    title: item.title,
    description: item.description,
    image: item.image,
    imageAlt: item.imageAlt,
    sticker: sticker(item.stickerCode),
  }));

  const marqueeWords = isAr
    ? ['اختبارات ذكية', 'تحديات يومية', 'جوائز ونقاط', 'متابعة تقدم', 'مشاركة مع الأصدقاء', 'تعلم ممتع']
    : ['Smart quizzes', 'Daily challenges', 'Points and rewards', 'Progress tracking', 'Share with friends', 'Learning that sticks'];

  const loopItems = marqueeWords.flatMap((word, i) => [
    { src: sticker(ORBIT_OUTER[i % ORBIT_OUTER.length]), alt: '', width: 30, height: 30 },
    { node: <span className="gl2-loop-word">{word}</span>, title: word },
  ]);

  return (
    <main
      ref={rootRef}
      className="guest-landing gl2 theme-page min-h-screen w-full max-w-[100vw] pb-20 select-none overflow-x-clip"
      dir={isAr ? 'rtl' : 'ltr'}
    >
      {/* ============ The field: the hero's own starfield, dissolving before the marquee ============ */}
      <div className="gl3-field-wrap">
      <div className="gl3-field" aria-hidden="true">
        {!isDark && <div className="gl3-field__wash" aria-hidden="true" />}
        {fieldReady && (
          <React.Suspense fallback={null}>
            <LazyGalaxy
              className="gl3-field__canvas"
              starColors={isDark ? ['#FCF6EE', '#2AC3BB', '#EE8361'] : ['#08222A', '#007472', '#B4552F']}
              lightMode={!isDark}
              transparent
              dpr={narrow ? 1.5 : 2}
              density={isDark ? 1 : 1.4}
              layers={3}
              starSize={isDark ? 0.8 : 1.15}
              starSpeed={0.35}
              speed={1}
              twinkleIntensity={0.3}
              glowIntensity={isDark ? 0.3 : 0.62}
              flareIntensity={isDark ? 1 : 1.6}
              saturation={0.2}
              mouseRepulsion={false}
              rotationSpeed={0.02}
              clickWarp={false}
              intro={false}
            />
          </React.Suspense>
        )}
        <div className="gl3-field__fog gl3-field__fog--top" />
      </div>

      {/* ============ HERO: sticker orbit system, on the page's own surface ============ */}
      <section className="wb-hero relative px-4 sm:px-6 lg:px-8 pt-32 sm:pt-36 pb-16 text-center"><div className="wb-glow wb-glow--a" aria-hidden="true" /><div className="wb-glow wb-glow--b" aria-hidden="true" /><div className="wb-card" style={{'--wb-r':'-7deg',top:'9rem',insetInlineStart:'3%',animationDelay:'.35s'} as React.CSSProperties} aria-hidden="true"><span className="wb-pill" style={{background:'#c8f169'}}>01 · اختبار</span><p className="mt-2 text-sm font-black">جاهز تتحدى نفسك؟</p><p className="text-xs opacity-60 font-bold">أسئلة · نقاط · نجوم</p></div><div className="wb-card" style={{'--wb-r':'6deg',top:'11rem',insetInlineEnd:'3%',animationDelay:'.5s'} as React.CSSProperties} aria-hidden="true"><span className="wb-pill" style={{background:'#ff7ac6'}}>02 · كوزمو</span><p className="mt-2 text-sm font-black">اشرحلي المحاضرة</p><p className="text-xs opacity-60 font-bold">ملفك يتحول لاختبار</p></div><div className="wb-card" style={{'--wb-r':'-4deg',bottom:'2.5rem',insetInlineStart:'6%',animationDelay:'.65s'} as React.CSSProperties} aria-hidden="true"><span className="wb-pill" style={{background:'#8ecbff'}}>03 · تقدم</span><p className="mt-2 text-sm font-black">مذاكرتي</p><p className="text-xs opacity-60 font-bold">موادك وخطتك في مكان واحد</p></div>
        <div className="gl2-stars" aria-hidden="true" />
        <div className="absolute top-24 left-1/2 -translate-x-1/2 w-[340px] sm:w-[620px] h-[340px] sm:h-[440px] rounded-full bg-gradient-to-tr from-[#007472]/25 via-[#2AC3BB]/15 to-[#EE8361]/20 blur-[110px] pointer-events-none -z-10" />

        <div className="gl2-orbit relative mx-auto mb-6 h-32 w-32 sm:h-40 sm:w-40" aria-hidden="true">
          <div className="gl2-orbit__core">
            <MainLogo size="lg" showText={false} />
          </div>
          <div className="gl2-orbit__ring gl2-orbit__ring--outer">
            {ORBIT_OUTER.map((code, i) => (
              <span key={code} className="gl2-orbit__sat" style={{ '--sat-i': i, '--sat-n': ORBIT_OUTER.length } as React.CSSProperties}>
                <span className="gl2-orbit__sat-icon gl2-orbit__sat-icon--sticker" style={{ '--sat-i': i } as React.CSSProperties}>
                  <img src={sticker(code)} alt="" loading="eager" />
                </span>
              </span>
            ))}
          </div>
          <div className="gl2-orbit__ring gl2-orbit__ring--inner">
            {ORBIT_INNER.map((code, i) => (
              <span key={code} className="gl2-orbit__sat" style={{ '--sat-i': i, '--sat-n': ORBIT_INNER.length } as React.CSSProperties}>
                <span className="gl2-orbit__sat-icon gl2-orbit__sat-icon--sticker gl2-orbit__sat-icon--small" style={{ '--sat-i': i } as React.CSSProperties}>
                  <img src={sticker(code)} alt="" loading="eager" />
                </span>
              </span>
            ))}
          </div>
        </div>

        <div className="inline-flex items-center justify-center gap-2 px-4 py-1.5 rounded-full bg-teal-500/10 dark:bg-[#007472]/25 text-[#005f5d] dark:text-[#2AC3BB] text-xs font-black tracking-wide mb-6 backdrop-blur-md border border-[#007472]/25 dark:border-[#2AC3BB]/35 max-w-[92vw]">
          <img src={sticker('2728')} alt="" className="h-4 w-4 shrink-0" />
          <DecryptedText
            text={eyebrow}
            speed={36}
            maxIterations={14}
            sequential
            animateOn="view"
            characters={isAr ? 'أبتثجحخدذرزسشصضطظعغفقكلمنهوي0123456789' : undefined}
          />
        </div>

        <h1 aria-label={headline} className={`${displayFont} font-black text-5xl sm:text-7xl lg:text-8xl tracking-tight leading-[1.18] max-w-5xl mx-auto`}>
          {headline.split(' ').map((w, i) => (
            <React.Fragment key={i}>
              {i === 1 ? (
                <span className="wb-select"><i aria-hidden="true" /><span aria-hidden="true" className="wb-word" style={{ '--wb-i': i } as React.CSSProperties}>{w}</span><span className="wb-cursor" aria-hidden="true">QuizSpace</span></span>
              ) : (
                <span aria-hidden="true" className="wb-word" style={{ '--wb-i': i } as React.CSSProperties}>{w}</span>
              )}{' '}
            </React.Fragment>
          ))}
        </h1>

        <p className="mt-6 text-sm sm:text-base lg:text-lg opacity-70 max-w-2xl mx-auto leading-relaxed font-medium">
          {isAr
            ? 'QuizSpace يجمع الاختبارات، التحديات، والجوائز في تجربة واحدة مصممة للطلاب والمعلمين — كل شيء يدور حول تقدمك.'
            : 'QuizSpace brings quizzes, challenges, and rewards into one experience for students and educators — everything revolves around your progress.'}
        </p>

        <div data-guide="home-start" className="gl3-hero__actions">
          <MagneticButton type="button" onClick={() => { void celebrate(); onLogin(); }} strength={0.3} className="gl3-cta gl3-cta--primary wb-cta">
            <span>{primaryLabel}</span>
            <ArrowLeft className="h-4 w-4 rtl:rotate-180" />
          </MagneticButton>
          <button type="button" onClick={onExplore} className="gl3-cta gl3-cta--ghost">
            <span>{secondaryLabel}</span>
          </button>
        </div>
      </section>
      </div>

      <section className="wb-band px-4 sm:px-6 lg:px-8 py-16 sm:py-20 text-center" data-reveal>
        <span className="wb-pill" style={{ background: '#c8f169' }}>{isAr ? '01 · ابدأ' : '01 · Start'}</span>
        <h2 className={`${displayFont} wb-band__title font-black text-4xl sm:text-6xl lg:text-7xl leading-[1.2] max-w-4xl mx-auto mt-5`}>
          {isAr ? 'خطوتك الجاية تبدأ من هنا' : 'Your next step starts here'}
        </h2>
        <svg className="mx-auto mt-2 w-56" viewBox="0 0 220 36" fill="none" aria-hidden="true"><path className="wb-signature" d="M6 26 C 40 4, 70 34, 104 16 S 176 6, 214 20" stroke="#c8f169" strokeWidth="4" strokeLinecap="round" /></svg>
        <p className="mt-3 text-sm sm:text-base opacity-70 font-medium max-w-xl mx-auto">{isAr ? 'اختبار من ملفك، شرح بالذكاء الاصطناعي، وخطة مذاكرة تمشي معاك يوم بيوم.' : 'A quiz from your file, AI explanations, and a study plan that moves with you daily.'}</p>
        <button type="button" onClick={() => { void celebrate(); onLogin(); }} className="wb-cta wb-beam mt-7 inline-flex min-h-12 items-center gap-2 rounded-full bg-[#c8f169] px-8 py-3 text-sm font-black text-[#101014] shadow-xl focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#c8f169] cursor-pointer">
          <span>{primaryLabel}</span><ArrowLeft className="h-4 w-4 rtl:rotate-180" />
        </button>
        <span className="wb-sparkle" style={{ top: '18%', insetInlineStart: '12%' }} aria-hidden="true" />
        <span className="wb-sparkle" style={{ top: '30%', insetInlineEnd: '14%', animationDelay: '.7s' }} aria-hidden="true" />
        <span className="wb-sparkle" style={{ top: '62%', insetInlineStart: '8%', animationDelay: '1.2s' }} aria-hidden="true" />
        <div className="mt-10 flex flex-wrap justify-center gap-8 text-center" aria-label={isAr ? 'أرقام المنصة' : 'Platform numbers'}>
          {[{ v: 3, s: '', l: isAr ? 'طرق تصنع بيها اختبارك' : 'ways to build a quiz' }, { v: 30, s: '', l: isAr ? 'سؤال في التوليدة الواحدة' : 'questions per generation' }, { v: 100, s: '%', l: isAr ? 'عربي من أوله لآخره' : 'Arabic, end to end' }].map((x) => (
            <div key={x.l}><div className="text-3xl sm:text-4xl font-black text-[#c8f169]"><NumberTicker value={x.v} suffix={x.s} /></div><div className="text-xs font-bold opacity-60 mt-1">{x.l}</div></div>
          ))}
        </div>
        <div className="wb-floor" aria-hidden="true">
          {(isAr ? ['تشريح', 'فسيولوجي', 'أدوية', 'تغذية', 'جراحة'] : ['Anatomy', 'Physiology', 'Pharma', 'Nutrition', 'Surgery']).map((c, i) => (
            <div key={c} className="wb-floor__card" style={{ animationDelay: `${i * 0.12}s` }}><span className="wb-pill" style={{ background: ['#c8f169', '#ff7ac6', '#8ecbff', '#ffd166', '#c4b5fd'][i] }}>0{i + 1}</span><p className="mt-2 text-sm font-black">{c}</p></div>
          ))}
        </div>
        <svg className="wb-wave absolute bottom-0 start-0" viewBox="0 0 1440 60" preserveAspectRatio="none" aria-hidden="true"><path d="M0 38 C 240 4, 480 62, 720 34 S 1200 2, 1440 36 L1440 60 L0 60 Z" fill="var(--app-bg, #f7f3ea)" opacity="0.14" /></svg>
      </section>

      {/* ============ React Bits LogoLoop: seamless sticker marquee ============ */}
      <section data-reveal dir="ltr" className="gl2-loop-band" aria-hidden="true">
        <LogoLoop
          logos={loopItems}
          speed={48}
          direction="left"
          width="100%"
          logoHeight={30}
          gap={44}
          pauseOnHover
          scaleOnHover
          fadeOut={false}
          ariaLabel={isAr ? 'مزايا المنصة' : 'Platform highlights'}
        />
      </section>

      {/* ============ Showcase: brand compositions in a Scroll Stack ============ */}
      <section className="gl3-showcase max-w-6xl mx-auto px-4 sm:px-6 lg:px-8 pt-14 sm:pt-20" data-showcase>
        <div className="text-center max-w-2xl mx-auto mb-8 sm:mb-12" data-reveal>
 <span className="text-xs font-black uppercase text-[#007472] dark:text-[#2AC3BB]">
            {isAr ? 'من داخل المنصة' : 'Inside the platform'}
          </span>
          <h2 className={`${displayFont} font-black text-2xl sm:text-4xl tracking-tight mt-2`}>
            <GradientText
              colors={['#007472', '#2AC3BB', '#EE8361', '#2AC3BB']}
              animationSpeed={9}
              className="font-black"
            >
              {isAr ? 'شاهد ما ستجده بعد تسجيل الدخول' : 'See what awaits after sign-in'}
            </GradientText>
          </h2>
          <p className="mt-3 text-xs sm:text-sm text-slate-600 dark:text-slate-400 font-medium leading-relaxed">
            {isAr
              ? 'لمحة عمّا يفتحه لك الحساب المجاني، مع مساحة للنمو وقتما تحتاج.'
              : 'A look at what a free account opens up, with room to grow whenever you need.'}
          </p>
        </div>

        <div ref={showcaseRef} className="gl3-showcase__stage">
          {showcaseReady ? (
            <React.Suspense fallback={null}>
              <LazyGuestShowcaseStack items={highlights} displayFont={displayFont} kicker={kicker} />
            </React.Suspense>
          ) : (
            <div className="gl3-showcase__placeholder" aria-hidden="true" />
          )}
        </div>
      </section>

      <LevelsJourneyShowcase lang={lang} displayFont={displayFont} />

      {/* ============ Gamification band with CircularText badge ============ */}
      <section className="max-w-6xl mx-auto px-4 sm:px-6 lg:px-8 py-12 sm:py-16">
        <div className="gl2-band flex flex-col md:flex-row items-center justify-between gap-8 py-10 px-6 sm:px-10 rounded-3xl" data-reveal>
          <div className="gl2-band__badge" aria-hidden="true">
            <CircularText
              text="QUIZSPACE * DAILY WINS * "
              spinDuration={18}
              onHover="speedUp"
              size={104}
              fontSize={11}
              letterSpacing={2}
              color={isDark ? '#FCF6EE' : '#0f172a'}
            />
            <span className="gl2-band__badge-core"><img src={sticker('1F3C6')} alt="" className="h-7 w-7" /></span>
          </div>

          <div className="max-w-2xl text-center md:text-start">
            <div className="inline-flex items-center gap-2 text-[#EE8361] font-black text-xs mb-2">
              <img src={sticker('1F525')} alt="" className="h-4 w-4" />
              <span>{isAr ? 'التقدم له قيمة' : 'Progress has value'}</span>
            </div>
            <h2 className={`${displayFont} font-black text-2xl sm:text-3xl text-slate-900 dark:text-[#FCF6EE] tracking-tight`}>
              {isAr ? 'حوّل التعلم اليومي إلى إنجازات ملموسة.' : 'Turn everyday learning into measurable wins.'}
            </h2>
            <p className="mt-2 text-xs sm:text-sm text-slate-600 dark:text-slate-400 font-medium leading-relaxed">
              {isAr
                ? 'سجّل دخولك لمتابعة التحديات، رصيد الجوائز، ونشاط حسابك من مكان واحد.'
                : 'Sign in to follow challenges, rewards, and your account activity from one place.'}
            </p>
          </div>

          <MagneticButton
            type="button"
            onClick={onLogin}
            strength={0.3}
            className="inline-flex min-h-12 items-center justify-center gap-2 rounded-full font-black text-sm px-8 py-3 transition-all duration-200 active:scale-95 shadow-xl shadow-[#EE8361]/25 cursor-pointer shrink-0 bg-[#EE8361] hover:brightness-110 text-[#14100c] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#EE8361]"
          >
            <span>{isAr ? 'الدخول إلى المنصة' : 'Enter the platform'}</span>
            <ChevronLeft className="h-4 w-4 rtl:rotate-180" />
          </MagneticButton>
        </div>
      </section>

      {/* ============ Footer: the contact strip, sitting in the page's own field ============ */}
      <section className="gl3-footer relative mx-auto w-full max-w-6xl px-4 pt-2 sm:px-6 lg:px-8">
        <div className="relative flex flex-col md:flex-row items-center justify-between gap-6 py-6 border-t border-black/5 dark:border-white/10 text-center md:text-start">
          <div>
            <div className="flex items-center justify-center md:justify-start gap-2 mb-1">
              <MainLogo size="sm" showText={true} />
            </div>
            <p className="text-xs text-slate-500 dark:text-slate-400 font-medium">
              {isAr
                ? 'هل تحتاج إلى مساعدة قبل البدء؟ فريق الدعم جاهز لمساعدتك.'
                : 'Need help before getting started? Our support team is ready.'}
            </p>
          </div>

          <div className="flex flex-wrap items-center justify-center gap-3">
            <a
              href="mailto:youssefbadawy5002@gmail.com"
              className="inline-flex min-h-11 items-center gap-2 rounded-full px-4 py-2 bg-black/5 dark:bg-white/5 hover:bg-black/10 dark:hover:bg-white/10 text-xs font-bold text-slate-700 dark:text-slate-300 transition-colors"
            >
              <Mail className="h-3.5 w-3.5" />
              <span>{isAr ? 'البريد الإلكتروني' : 'Email'}</span>
            </a>
            <a
              href="tel:01018995002"
              className="inline-flex min-h-11 items-center gap-2 rounded-full px-4 py-2 bg-black/5 dark:bg-white/5 hover:bg-black/10 dark:hover:bg-white/10 text-xs font-bold text-slate-700 dark:text-slate-300 transition-colors"
            >
              <Phone className="h-3.5 w-3.5" />
              <span>{isAr ? 'اتصل بالدعم' : 'Call support'}</span>
            </a>
            <a
              href="https://wa.me/201018995002"
              target="_blank"
              rel="noopener noreferrer"
              className="inline-flex min-h-11 items-center gap-2 rounded-full px-4 py-2 bg-emerald-500 hover:bg-emerald-600 text-xs font-black text-white transition-colors shadow-sm"
            >
              <MessageCircle className="h-3.5 w-3.5" />
              <span>{isAr ? 'واتساب' : 'WhatsApp'}</span>
            </a>
          </div>
        </div>
      </section>
    </main>
  );
}
