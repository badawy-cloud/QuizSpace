import React from 'react';
import { ArrowLeft, ArrowRight, BookOpenCheck, FileUp, MessagesSquare, Sparkles, Trophy, User } from 'lucide-react';

const BADGE_ART = ['badge-ac1', 'badge-ac3', 'badge-ac2'];

function assetBase(): string {
  return import.meta.env.BASE_URL || '/';
}

/** A page of notes turning into answer options: the file-to-quiz flow, drawn rather than photographed. */
function FileToQuizArt() {
  return (
    <div aria-hidden="true" className="relative mx-auto aspect-[16/10] w-full max-w-[420px]">
      <span className="absolute start-6 top-6 h-24 w-24 rounded-full bg-[#2AC3BB]/20 blur-2xl" />
      <div className="absolute start-0 top-4 w-[48%] -rotate-6 rounded-2xl border border-slate-900/10 bg-white p-3 shadow-[0_16px_30px_rgba(15,23,42,0.14)] dark:border-white/10 dark:bg-[#0b2b2a]">
        <div className="mb-2.5 flex items-center gap-1.5">
          <span className="flex h-6 w-6 items-center justify-center rounded-lg bg-[#EE8361]/20 text-[#EE8361]">
            <FileUp className="h-3.5 w-3.5" />
          </span>
          <span className="h-1.5 w-9 rounded-full bg-slate-900/15 dark:bg-white/20" />
        </div>
        {[100, 82, 94, 66, 88].map((width, index) => (
          <span key={index} className="mb-1.5 block h-1.5 rounded-full bg-slate-900/10 dark:bg-white/15" style={{ width: `${width}%` }} />
        ))}
      </div>

      <div className="absolute end-0 top-1/2 w-[50%] -translate-y-1/2 space-y-2">
        {[0, 1, 2].map((index) => (
          <div
            key={index}
            className="flex items-center gap-2 rounded-xl border border-slate-900/10 bg-white/95 p-2 shadow-[0_10px_20px_rgba(15,23,42,0.10)] dark:border-white/10 dark:bg-[#0b2b2a]"
          >
            <span className={`h-3.5 w-3.5 shrink-0 rounded-full border-2 ${index === 0 ? 'border-[#2AC3BB] bg-[#2AC3BB]' : 'border-slate-300 dark:border-slate-600'}`} />
            <span className="h-1.5 flex-1 rounded-full bg-slate-900/12 dark:bg-white/15" />
          </div>
        ))}
      </div>

      <span className="absolute left-1/2 top-1/2 flex h-9 w-9 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full bg-[#EE8361] text-[#14100c] shadow-lg shadow-[#EE8361]/35">
        <Sparkles className="h-4 w-4" strokeWidth={2.6} />
      </span>
    </div>
  );
}

/** A class board with results coming in and a class chat beside it. */
function ClassroomArt() {
  return (
    <div aria-hidden="true" className="relative mx-auto aspect-[16/10] w-full max-w-[420px]">
      <span className="absolute end-4 top-4 h-24 w-24 rounded-full bg-[#007472]/20 blur-2xl" />
      <div className="absolute inset-x-0 top-2 rounded-2xl border border-slate-900/10 bg-white/95 p-3 shadow-[0_14px_28px_rgba(15,23,42,0.12)] dark:border-white/10 dark:bg-[#0b2b2a]">
        <div className="mb-2 flex items-center gap-1.5">
          <BookOpenCheck className="h-3.5 w-3.5 text-[#007472] dark:text-[#2AC3BB]" />
          <span className="h-1.5 w-12 rounded-full bg-slate-900/15 dark:bg-white/20" />
        </div>
        <div className="flex items-end gap-2">
          {[34, 58, 44, 70].map((height, index) => (
            <span
              key={index}
              className="w-full rounded-t-md bg-gradient-to-t from-[#007472] to-[#2AC3BB]"
              style={{ height: `${height}px`, opacity: 0.55 + index * 0.12 }}
            />
          ))}
        </div>
      </div>

      <div className="absolute bottom-0 end-0 w-[52%] rounded-2xl bg-[#EE8361] p-2.5 shadow-lg shadow-[#EE8361]/25">
        <span className="block h-1.5 w-4/5 rounded-full bg-[#14100c]/45" />
        <span className="mt-1.5 block h-1.5 w-3/5 rounded-full bg-[#14100c]/30" />
        <span className="absolute -bottom-1 end-4 h-3 w-3 rotate-45 rounded-[3px] bg-[#EE8361]" />
      </div>

      <div className="absolute bottom-1 start-0 flex">
        {['bg-[#007472]', 'bg-[#2AC3BB]', 'bg-[#EE8361]'].map((color, index) => (
          <span
            key={color}
            className={`flex h-8 w-8 items-center justify-center rounded-full ${color} text-white ring-2 ring-white first:ms-0 -ms-2 dark:ring-[#04201f]`}
            style={{ zIndex: 3 - index }}
          >
            <User className="h-4 w-4" strokeWidth={2.4} />
          </span>
        ))}
      </div>
    </div>
  );
}

/** The product's own badge art, laid out like a shelf of unlocks. */
function BadgesArt() {
  const base = assetBase();
  return (
    <div aria-hidden="true" className="relative mx-auto flex aspect-[16/10] w-full max-w-[420px] items-center justify-center">
      <span className="absolute inset-8 rounded-full bg-[#2AC3BB]/15 blur-2xl" />
      {BADGE_ART.map((name, index) => (
        <img
          key={name}
          src={`${base}badges/${name}.webp`}
          alt=""
          loading="lazy"
          decoding="async"
          className={`relative drop-shadow-[0_10px_18px_rgba(15,23,42,0.28)] ${
            index === 1 ? 'z-10 -mt-6 h-[46%] w-[46%]' : 'h-[34%] w-[34%]'
          } ${index === 0 ? 'rotate-[-10deg]' : index === 2 ? 'rotate-[10deg]' : ''}`}
        />
      ))}
      <div className="absolute inset-x-8 bottom-4 h-2 overflow-hidden rounded-full bg-slate-900/10 dark:bg-white/10">
        <span className="block h-full w-2/3 rounded-full bg-gradient-to-r from-[#007472] to-[#2AC3BB]" />
      </div>
    </div>
  );
}

interface StoryCopy {
  eyebrow: string;
  title: string;
  body: string;
  cta: string;
}

export interface HomeStorySectionsProps {
  isAr: boolean;
  /** The create screen, opened on the file flow. */
  onCreateFromFile: () => void;
  onNavigateTab: (tab: string) => void;
}

export default function HomeStorySections({ isAr, onCreateFromFile, onNavigateTab }: HomeStorySectionsProps) {
  const Arrow = isAr ? ArrowLeft : ArrowRight;

  const fileCopy: StoryCopy = {
    eyebrow: isAr ? 'من ملفك لاختبار' : 'From your file',
    title: isAr ? 'ارفع المحاضرة… وجهّزنا الأسئلة' : 'Upload the lecture, get the questions',
    body: isAr
      ? 'PDF أو صورة أو ملف وورد، عربي أو إنجليزي. نقرأ المحتوى ونطلع منه أسئلة اختيار من متعدد، وعدد الأسئلة يزيد مع حجم الملف.'
      : 'A PDF, an image or a Word file, Arabic or English. We read it and build multiple-choice questions from it, and the count grows with the material.',
    cta: isAr ? 'ولّد اختبار من ملف' : 'Generate from a file',
  };

  const classroomCopy: StoryCopy = {
    eyebrow: isAr ? 'غرف الدراسة' : 'Classrooms',
    title: isAr ? 'فصلك كله في مكان واحد' : 'Your whole class in one place',
    body: isAr
      ? 'افتح غرفة لفصلك، ابعت فيها الاختبارات، وتابع مين حل ومين لسه، مع شات ومهام للفصل.'
      : 'Open a room for your class, share quizzes in it, and follow who has solved them, with class chat and tasks.',
    cta: isAr ? 'افتح غرف الدراسة' : 'Open classrooms',
  };

  const badgeCopy: StoryCopy = {
    eyebrow: isAr ? 'المستويات والشارات' : 'Levels and badges',
    title: isAr ? 'كل اختبار بيقرّبك من شارة' : 'Every quiz moves you closer to a badge',
    body: isAr
      ? 'خبرة بتزيد مع كل اختبار تحله، وشارات بتتفتح لما توصل لإنجاز معيّن، ولكل شارة احتفال صغير خاص بيها.'
      : 'XP that grows with every quiz you solve, badges that unlock at milestones, and a small celebration for each one.',
    cta: isAr ? 'شوف شاراتك' : 'See your badges',
  };

  const ctaClass =
    'inline-flex items-center justify-center gap-2 rounded-full bg-[#EE8361] px-5 py-3 text-xs font-black text-[#14100c] shadow-md shadow-[#EE8361]/25 transition duration-200 hover:-translate-y-0.5 hover:brightness-110 active:scale-[0.98] sm:text-sm';

  return (
    <section className="mx-auto mb-10 max-w-5xl px-4 sm:px-6 lg:px-8" aria-label={isAr ? 'أقسام فضاء الاختبارات' : 'What you can do on Quiz Space'}>
      <div className="relative overflow-hidden rounded-[32px] border border-[#2AC3BB]/25 bg-gradient-to-br from-[#007472]/10 via-white/70 to-[#EE8361]/10 p-5 shadow-[0_14px_36px_rgba(15,23,42,0.06)] backdrop-blur-md dark:border-white/10 dark:from-[#007472]/25 dark:via-[#04201f]/70 dark:to-[#EE8361]/10 sm:p-7">
        <div className="grid items-center gap-6 md:grid-cols-[minmax(0,1fr)_minmax(0,1.02fr)]">
          <div className="order-2 text-end md:order-1">
            <span className="inline-flex items-center gap-1.5 rounded-full bg-[#007472]/12 px-2.5 py-1 text-[11px] font-black text-[#007472] dark:bg-[#2AC3BB]/15 dark:text-[#2AC3BB]">
              <FileUp className="h-3 w-3" />
              {fileCopy.eyebrow}
            </span>
            <h2 className="mt-2.5 text-xl font-black leading-snug tracking-tight text-slate-950 dark:text-[#FCF6EE] sm:text-2xl">{fileCopy.title}</h2>
            <p className="mt-2 max-w-md text-[13px] font-medium leading-6 text-slate-600 dark:text-slate-300 sm:text-sm">{fileCopy.body}</p>
            <button type="button" onClick={onCreateFromFile} className={`mt-4 ${ctaClass}`}>
              <FileUp className="h-4 w-4" />
              <span>{fileCopy.cta}</span>
              <Arrow className="h-4 w-4" />
            </button>
          </div>
          <div className="order-1 md:order-2">
            <FileToQuizArt />
          </div>
        </div>
      </div>

      <div className="mt-4 grid gap-4 md:grid-cols-2">
        {[
          { copy: classroomCopy, art: <ClassroomArt />, tab: 'classrooms', icon: MessagesSquare },
          { copy: badgeCopy, art: <BadgesArt />, tab: 'achievements', icon: Trophy },
        ].map(({ copy, art, tab, icon: Icon }) => (
          <div
            key={tab}
            className="flex flex-col justify-between overflow-hidden rounded-[28px] border border-slate-200/80 bg-white/75 p-4 shadow-[0_12px_30px_rgba(15,23,42,0.05)] backdrop-blur-md dark:border-white/10 dark:bg-[#072424]/60 sm:p-5"
          >
            <div className="rounded-[22px] bg-gradient-to-b from-[#007472]/[0.07] to-transparent p-1 dark:from-[#2AC3BB]/10">{art}</div>
            <div className="mt-3 text-end">
              <span className="inline-flex items-center gap-1.5 rounded-full bg-slate-900/[0.06] px-2.5 py-1 text-[11px] font-black text-slate-600 dark:bg-white/10 dark:text-slate-300">
                <Icon className="h-3 w-3" />
                {copy.eyebrow}
              </span>
              <h3 className="mt-2 text-base font-black leading-snug tracking-tight text-slate-950 dark:text-[#FCF6EE] sm:text-lg">{copy.title}</h3>
              <p className="mt-1.5 text-[12px] font-medium leading-6 text-slate-600 dark:text-slate-300 sm:text-[13px]">{copy.body}</p>
              <button type="button" onClick={() => onNavigateTab(tab)} className={`mt-3.5 w-full sm:w-auto ${ctaClass}`}>
                <span>{copy.cta}</span>
                <Arrow className="h-4 w-4" />
              </button>
            </div>
          </div>
        ))}
      </div>
    </section>
  );
}
