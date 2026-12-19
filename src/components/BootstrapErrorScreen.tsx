import React from 'react';
import { AlertTriangle, Mail, MessageCircle } from 'lucide-react';

/**
 * The screen for "we could not finish starting the app".
 *
 * The app cannot paint until the session check and the account read finish, and both used to be able
 * to wait forever: the page sat on "جارٍ التحقق من جلسة الدخول..." or on its skeleton, with no error,
 * no retry and nothing a person could do but reload into the same wait. This screen is the honest
 * version of that state: what happened, in plain words, one button that starts the whole start-up
 * again, and two ways to reach a human that do not depend on this app loading anything.
 *
 * No error codes, no stack traces: nobody can act on those, and they make a bad moment worse.
 */
export default function BootstrapErrorScreen({
  lang,
  failures,
  onRetry,
}: {
  lang: 'ar' | 'en';
  /** How many start-up attempts have failed in a row. The wording changes after the second. */
  failures: number;
  onRetry: () => void;
}) {
  const isAr = lang === 'ar';
  const repeated = failures > 1;
  const title = isAr
    ? (repeated ? 'السيرفر مش بيرد علينا دلوقتي' : 'تعذر تجهيز الصفحة')
    : (repeated ? 'Our servers are not answering' : 'The page could not start');
  const body = isAr
    ? (repeated
      ? 'جرّبنا أكتر من مرة والاتصال بالسيرفر مش بيكمل. استنى دقيقة وجرّب تاني، ولو المشكلة كملت كلّمنا على واتساب أو ابعتلنا إيميل وهنشوفها معاك.'
      : 'الصفحة محتاجة تتأكد من حسابك الأول ومقدرتش توصل للسيرفر. تأكد إن الإنترنت شغال وجرّب تاني.')
    : (repeated
      ? 'We tried more than once and could not reach the server. Wait a minute and try again, or message us on WhatsApp or email and we will look into it with you.'
      : 'The page has to check your account before it can open, and could not reach the server. Check your connection and try again.');

  return (
    <main
      dir={isAr ? 'rtl' : 'ltr'}
      className="fixed inset-0 z-[10001] flex min-h-[100dvh] items-center justify-center bg-slate-50 px-6 py-10 text-slate-900 dark:bg-[#031717] dark:text-slate-100"
      style={{ fontFamily: 'Cairo, sans-serif' }}
    >
      <section className="mx-auto flex max-w-md flex-col items-center text-center" role="alert">
        <div className="mb-4 flex h-14 w-14 items-center justify-center rounded-2xl bg-amber-500/15 text-amber-500">
          <AlertTriangle className="h-7 w-7" />
        </div>
        <h1 className="text-xl font-black">{title}</h1>
        <p className="mt-3 text-sm leading-7 text-slate-600 dark:text-slate-300">{body}</p>
        <button
          type="button"
          onClick={onRetry}
          className="mt-6 min-h-11 rounded-xl bg-orange-600 px-6 py-2.5 text-sm font-bold text-white transition-colors hover:bg-orange-500"
        >
          {isAr ? 'إعادة المحاولة' : 'Try again'}
        </button>
        <div className="mt-5 flex flex-wrap items-center justify-center gap-2">
          <a
            href="https://wa.me/201018995002"
            target="_blank"
            rel="noreferrer"
            className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-emerald-500/30 bg-emerald-500/10 px-4 py-2 text-sm font-bold text-emerald-600 hover:bg-emerald-500/20 dark:text-emerald-400"
          >
            <MessageCircle className="h-4 w-4" />
            {isAr ? 'كلّمنا على واتساب' : 'Message us on WhatsApp'}
          </a>
          <a
            href="mailto:youssefbadawy5002@gmail.com"
            className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-slate-300 bg-white/70 px-4 py-2 text-sm font-bold text-slate-700 hover:bg-slate-100 dark:border-slate-700 dark:bg-white/5 dark:text-slate-200 dark:hover:bg-white/10"
          >
            <Mail className="h-4 w-4" />
            youssefbadawy5002@gmail.com
          </a>
        </div>
      </section>
    </main>
  );
}
