import React from 'react';
import { BookOpen, BrainCircuit, FileText, GraduationCap, ArrowUpLeft } from 'lucide-react';
import { CosmoMascot } from '../mascot/CosmoMascot';
import { CosmoPalette } from './CosmoPalette';
import { MagneticButton } from '../reactbits';

export const STARTERS = [
  {
    icon: BookOpen,
    title: 'اشرحلي درس أو مفهوم معقد',
    sub: 'تبسيط النظريات والقوانين بأمثلة عملية',
    color: '#2AC3BB',
    bg: 'rgba(42,195,187,0.09)',
    border: 'rgba(42,195,187,0.24)',
  },
  {
    icon: BrainCircuit,
    title: 'لخصلي محتوى ملف أو محاضرة',
    sub: 'استخراج الأفكار الرئيسية والمفاهيم المهمة',
    color: '#5BC0EB',
    bg: 'rgba(91,192,235,0.09)',
    border: 'rgba(91,192,235,0.24)',
  },
  {
    icon: FileText,
    title: 'دوّر لي في اختباراتي',
    sub: 'ابحث بين اختباراتك وافتح أي واحد بضغطة',
    color: '#EE8361',
    bg: 'rgba(238,131,97,0.09)',
    border: 'rgba(238,131,97,0.24)',
  },
  {
    icon: GraduationCap,
    title: 'ضع لي خطة مراجعة للامتحان',
    sub: 'جدول دراسي مركز وتوقعات لأهم الأسئلة',
    color: '#B0894F',
    bg: 'rgba(176,137,79,0.09)',
    border: 'rgba(176,137,79,0.28)',
  },
];

export function CosmoWelcomeHero({
  userName,
  theme,
  isAr,
  onSelectStarter,
}: {
  userName?: string;
  theme: CosmoPalette;
  isAr: boolean;
  onSelectStarter: (title: string) => void;
}) {
  const firstName = (userName || '').trim().split(/\s+/)[0] || '';
  const description = isAr
    ? 'اسأل كوزمو بشكل طبيعي. ارفع ملفًا، اطلب شرحًا، لخّص نصًا، أو ابحث في اختباراتك.'
    : 'Ask naturally. Upload a file, request an explanation, summarize text, or search your quizzes.';

  return (
    <div className="flex px-3 py-2 pb-4 sm:px-8 sm:py-5 sm:pb-6" dir={isAr ? 'rtl' : 'ltr'}>
      <div className="mx-auto w-full max-w-[56rem]">
        <div className="mx-auto max-w-2xl text-center">
          {/* الدايرة المعتمدة: الشخصية كاملة من غير قصّ، بحالة ترحيب */}
          <div className="relative mx-auto mb-2 w-fit sm:mb-3">
            <CosmoMascot state="welcome" size={64} />
            <span className="absolute bottom-1 right-1 h-3.5 w-3.5 rounded-full border-2 border-white bg-emerald-400 dark:border-slate-900" aria-label={isAr ? 'متصل' : 'Online'} />
          </div>
          <h1 className="mx-auto max-w-xl text-balance text-xl font-black leading-[1.35] tracking-tight sm:text-3xl sm:leading-[1.3]" style={{ color: theme.FG }}>
            {isAr ? (
              <>إزاي أساعدك{firstName ? <> <span className="whitespace-nowrap">يا <bdi dir="auto">{firstName}</bdi>؟</span></> : '؟'}</>
            ) : (
              <>How can I help{firstName ? <>,{' '}<bdi>{firstName}</bdi></> : ''}?</>
            )}
          </h1>
          <p className="mx-auto mt-1.5 max-w-xl text-[13px] leading-6 sm:mt-3 sm:text-sm sm:leading-7" style={{ color: theme.MUTED }}>
            {description}
          </p>

          <div className="mt-3 hidden flex-wrap items-center justify-center gap-2 text-xs font-semibold sm:flex" style={{ color: theme.SUBTLE_TEXT }}>
            <span className="rounded-full border px-3 py-1.5" style={{ borderColor: theme.BORDER_SOFT, background: theme.HOVER_SOFT }}>
              {isAr ? 'شرح واضح' : 'Clear explanations'}
            </span>
            <span className="rounded-full border px-3 py-1.5" style={{ borderColor: theme.BORDER_SOFT, background: theme.HOVER_SOFT }}>
              {isAr ? 'تحليل الملفات' : 'File analysis'}
            </span>
            <span className="rounded-full border px-3 py-1.5" style={{ borderColor: theme.BORDER_SOFT, background: theme.HOVER_SOFT }}>
              {isAr ? 'بحث وأدوات ذكية' : 'Smart tools'}
            </span>
          </div>
        </div>

        <div className="mt-3 grid w-full grid-cols-1 gap-2 sm:mt-5 sm:grid-cols-2 sm:gap-3">
          {STARTERS.map(({ icon: Icon, title, sub, color, bg, border }) => (
            <MagneticButton
              key={title}
              type="button"
              strength={0.12}
              onClick={() => onSelectStarter(title)}
              className="group flex min-h-[52px] w-full items-center gap-3 rounded-2xl border p-2.5 text-right transition-colors duration-200 hover:border-[#2AC3BB]/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] focus-visible:ring-offset-2 sm:min-h-[80px] sm:p-4"
              style={{ background: theme.CARD, borderColor: theme.BORDER, color: theme.FG }}
              aria-label={title}
            >
              <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border transition-transform duration-200 motion-safe:group-hover:rotate-[-4deg] motion-safe:group-hover:scale-105" style={{ background: bg, borderColor: border }}>
                <Icon className="h-5 w-5" style={{ color }} aria-hidden="true" />
              </span>
              <span className="min-w-0 flex-1">
                <span className="block truncate text-sm font-bold">{title}</span>
                <span className="mt-1 hidden truncate text-xs sm:block" style={{ color: theme.MUTED }}>{sub}</span>
              </span>
              <ArrowUpLeft className="h-4 w-4 shrink-0 opacity-40 transition duration-200 motion-safe:group-hover:-translate-x-0.5 motion-safe:group-hover:-translate-y-0.5 group-hover:opacity-100" style={{ color }} aria-hidden="true" />
            </MagneticButton>
          ))}
        </div>

        <p className="mt-3 hidden text-center text-xs sm:mt-4 sm:block" style={{ color: theme.SUBTLE_TEXT }}>
          {isAr ? 'أو اكتب طلبك مباشرة في مربع المحادثة بالأسفل' : 'Or write your request directly in the composer below'}
        </p>
      </div>
    </div>
  );
}

export default CosmoWelcomeHero;
