import React from 'react';
import { LockKeyhole, PenTool, Star } from 'lucide-react';
import WhiteboardLessonCard from '../components/whiteboard/WhiteboardLessonCard';
import LockedBoardPreview from '../components/whiteboard/LockedBoardPreview';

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
      <section className="mx-auto w-full max-w-4xl px-3 py-4 sm:px-6 sm:py-6" dir={dir} data-testid="whiteboard-members-only">
        <div className="relative overflow-hidden rounded-3xl border border-amber-200/70 shadow-xl shadow-[#007472]/10 dark:border-white/10">
          {/* A real board, frozen under the ice: the member sees what the plan buys before paying. */}
          <LockedBoardPreview />
          <div className="relative z-10 flex min-h-[60vh] items-center justify-center px-4 py-10 sm:min-h-[66vh]">
            <div className="w-full max-w-md rounded-3xl border border-white/70 bg-white/80 p-7 text-center shadow-2xl shadow-black/15 backdrop-blur-xl dark:border-white/10 dark:bg-slate-950/75 sm:p-9">
              <div className="mx-auto mb-5 flex h-14 w-14 items-center justify-center rounded-2xl bg-gradient-to-br from-amber-400 via-[#EE8361] to-[#007472] shadow-lg shadow-amber-500/25">
                <LockKeyhole className="h-7 w-7 text-white" aria-hidden="true" />
              </div>
              <h1 data-guide="whiteboard-head" className="text-2xl font-black text-slate-900 dark:text-white">
                {isAr ? 'السبورة الذكية لمشتركي الذهبية والماسية' : 'The AI whiteboard is for Gold and Diamond members'}
              </h1>
              <p className="mx-auto mt-4 max-w-sm text-sm leading-7 text-slate-600 dark:text-slate-300">
                {isAr
                  ? 'اللي ورا الزجاج ده سبورة حقيقية: كوزمو بيشرح أي موضوع أو ملف بالكتابة والرسم وبصوته.'
                  : 'Behind this glass is a real board: Cosmo explains any topic or file in handwriting, drawings and his own voice.'}
              </p>
              <button
                type="button"
                onClick={onOpenBilling}
                className="mt-7 inline-flex items-center gap-2 rounded-2xl bg-[#EE8361] px-6 py-3 text-sm font-black text-[#14100c] shadow-lg shadow-[#007472]/20 transition hover:-translate-y-0.5 hover:shadow-xl hover:shadow-[#EE8361]/25"
              >
                <Star className="h-4 w-4 text-white" aria-hidden="true" />
                <span>{isAr ? 'عرض الباقات وتفعيل العضوية' : 'View plans and activate membership'}</span>
              </button>
              <p className="mx-auto mt-4 max-w-xs text-xs leading-6 text-slate-500 dark:text-slate-400">
                {isAr
                  ? 'فعّل باقتك وارجع للسبورة، وهتلاقيها فتحت وشرحتلك.'
                  : 'Activate a plan and come back: the board opens and explains.'}
              </p>
            </div>
          </div>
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
