import React from 'react';
import { Mail, MessageCircle } from 'lucide-react';
import { SUPPORT_EMAIL, SUPPORT_EMAIL_URL, SUPPORT_WHATSAPP_URL } from '../lib/supportContact';

/**
 * The two ways out of the app that still work when a screen cannot render.
 *
 * An error screen used to send people to the support page, which is a closed loop when the support
 * page is the one that failed. WhatsApp and email leave the app, so they work from any crash.
 */
export default function SupportContactLinks({ lang, className = '' }: { lang: 'ar' | 'en'; className?: string }) {
  const isAr = lang === 'ar';
  const base = 'inline-flex min-h-11 items-center gap-2 rounded-xl border px-4 py-2 text-sm font-bold transition-colors';
  return (
    <div className={`flex flex-wrap items-center justify-center gap-2 ${className}`}>
      <a
        href={SUPPORT_WHATSAPP_URL}
        target="_blank"
        rel="noreferrer"
        className={`${base} border-emerald-500/30 bg-emerald-500/10 text-emerald-600 hover:bg-emerald-500/20 dark:text-emerald-400`}
      >
        <MessageCircle className="h-4 w-4" />
        {isAr ? 'كلّمنا على واتساب' : 'Message us on WhatsApp'}
      </a>
      <a
        href={SUPPORT_EMAIL_URL}
        className={`${base} border-slate-300 bg-white/70 text-slate-700 hover:bg-slate-100 dark:border-slate-700 dark:bg-white/5 dark:text-slate-200 dark:hover:bg-white/10`}
      >
        <Mail className="h-4 w-4" />
        {SUPPORT_EMAIL}
      </a>
    </div>
  );
}
