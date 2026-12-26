import React from 'react';
import { LockKeyhole, PenTool, Star } from 'lucide-react';
import WhiteboardLessonCard from '../components/whiteboard/WhiteboardLessonCard';

export interface WhiteboardPageProps {
  lang: 'ar' | 'en';
  isPremium: boolean;
  planName: string;
  /**
   * Server-verified Gold/Diamond entitlement (lib/whiteboard/access.ts). The page renders the board
   * only when this is true; the Worker re-checks the same users row before it generates a lesson.
   */
  hasAccess: boolean;
  onOpenBilling: () => void;
}

export function WhiteboardPage({ lang, isPremium, planName, hasAccess, onOpenBilling }: WhiteboardPageProps) {
  const isAr = lang === 'ar';
  const dir = isAr ? 'rtl' : 'ltr';

  if (!hasAccess) {
    return (
      <section className="mx-auto flex min-h-[65vh] w-full max-w-xl items-center justify-center px-4 py-12 sm:px-6" dir={dir} data-testid="whiteboard-members-only">
        <div className="w-full rounded-3xl border border-amber-200/70 bg-white/90 p-8 text-center shadow-xl shadow-amber-500/10 backdrop-blur-xl dark:border-amber-500/20 dark:bg-slate-950/90 sm:p-10">
          <div className="mx-auto mb-5 flex h-16 w-16 items-center justify-center rounded-2xl bg-gradient-to-br from-amber-400 via-[#EE8361] to-[#007472] text-3xl shadow-lg shadow-amber-500/25">
            <LockKeyhole className="h-8 w-8 text-white" aria-hidden="true" />
          </div>
          <h1 data-guide="whiteboard-head" className="text-2xl font-black text-slate-900 dark:text-white">
            {isAr ? 'السبورة الذكية لمشتركي الذهبية والماسية' : 'The AI whiteboard is for Gold and Diamond members'}
          </h1>
          <p className="mx-auto mt-4 max-w-md text-sm leading-7 text-slate-600 dark:text-slate-300">
            {isAr
              ? 'الشرح على السبورة بالكتابة والرسم والصوت متاح للباقات الذهبية والماسية فقط. فعّل باقتك من صفحة الباقات وارجع للسبورة.'
              : 'Whiteboard explanations with handwriting, drawing and voice are available on the Gold and Diamond plans only. Activate a plan from the plans page and come back to the whiteboard.'}
          </p>
          <button
            type="button"
            onClick={onOpenBilling}
            className="mt-7 inline-flex items-center gap-2 rounded-2xl bg-[#EE8361] px-6 py-3 text-sm font-black text-[#14100c] shadow-lg shadow-[#007472]/20 transition hover:-translate-y-0.5 hover:shadow-xl hover:shadow-[#EE8361]/25"
          >
            <Star className="h-4 w-4 text-white" aria-hidden="true" />
            <span>{isAr ? 'عرض الباقات وتفعيل العضوية' : 'View plans and activate membership'}</span>
          </button>
        </div>
      </section>
    );
  }

  return (
    <section className="mx-auto w-full max-w-4xl px-3 py-4 sm:px-6 sm:py-6" dir={dir} data-testid="whiteboard-page">
      <header data-guide="whiteboard-head" className="mb-4 flex items-center gap-3">
        <span className="flex h-12 w-12 shrink-0 items-center justify-center rounded-2xl bg-gradient-to-br from-[#007472] via-[#2AC3BB] to-[#EE8361] shadow-lg shadow-[#007472]/25">
          <PenTool className="h-6 w-6 text-white" aria-hidden="true" />
        </span>
        <div className="min-w-0">
          <h1 className="font-display text-xl font-black text-slate-900 dark:text-white sm:text-2xl">
            {isAr ? 'السبورة الذكية' : 'AI Whiteboard'}
          </h1>
          <p className="mt-1 text-xs font-medium leading-6 text-slate-500 dark:text-slate-400 sm:text-sm">
            {isAr
              ? 'اكتب موضوعًا أو أرفق ملفك، ودع كوزمو يشرحه على سبورة تفاعلية بالكتابة والرسم والصوت.'
              : 'Type a topic or attach your file, and let Cosmo explain it on an interactive whiteboard with handwriting, drawing and voice.'}
          </p>
        </div>
      </header>
      <WhiteboardLessonCard lang={lang} isPremium={isPremium} planName={planName} defaultOpen />
    </section>
  );
}

export default WhiteboardPage;
