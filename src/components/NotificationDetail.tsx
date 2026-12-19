import React from 'react';
import { createPortal } from 'react-dom';
import { Ticket, X } from 'lucide-react';
import { isOfferLink, openAppLink } from '../lib/appLinks';

export interface NotificationDetailData {
  title: string;
  body?: string | null;
  message?: string | null;
  created_at: string;
  link?: string | null;
}

interface NotificationDetailProps {
  notification: NotificationDetailData;
  lang: 'ar' | 'en';
  onClose: () => void;
  /** Extra cleanup when the reader follows the link (for example closing the bell dropdown). */
  onFollowLink?: () => void;
  /** Primary action for tab-based notifications (feature announcements). */
  actionLabel?: string;
  onAction?: () => void;
}

/** Full-text reader for one notification: complete title, body and date, plus a way into the offer. */
export function NotificationDetail({ notification, lang, onClose, onFollowLink, actionLabel, onAction }: NotificationDetailProps) {
  const isAr = lang === 'ar';
  const hasLink = !!notification.link;
  const offerLink = isOfferLink(notification.link);
  const linkLabel = offerLink ? (isAr ? 'شاهد العرض' : 'View offer') : (isAr ? 'فتح' : 'Open');

  React.useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  const followLink = () => {
    if (!openAppLink(notification.link)) return;
    onFollowLink?.();
    onClose();
  };

  // Portal to document.body: inside a transformed/filtered ancestor (the
  // notification center page has them) `fixed` is no longer viewport-relative
  // and the dialog rendered below the fold, unreachable.
  return createPortal(
    <div
      className="fixed inset-0 z-[1100] flex items-center justify-center bg-slate-900/60 p-4 backdrop-blur-sm"
      dir={isAr ? 'rtl' : 'ltr'}
      role="dialog"
      aria-modal="true"
      aria-label={notification.title}
      onClick={onClose}
    >
      <div
        className="relative w-full max-w-md rounded-3xl border border-slate-200/80 bg-white p-5 shadow-2xl dark:border-slate-700 dark:bg-slate-900"
        onClick={(event) => event.stopPropagation()}
      >
        <button
          type="button"
          onClick={onClose}
          aria-label={isAr ? 'إغلاق' : 'Close'}
          className="absolute end-3 top-3 flex h-8 w-8 items-center justify-center rounded-full bg-slate-100 text-slate-500 transition hover:bg-slate-200 dark:bg-slate-800 dark:text-slate-300 dark:hover:bg-slate-700"
        >
          <X className="h-4 w-4" />
        </button>
        <div className="pe-8">
          <h3 className="text-base font-black text-slate-900 dark:text-white">{notification.title}</h3>
          <time className="mt-1 block text-xs font-medium text-slate-500 dark:text-slate-400">
            {new Date(notification.created_at).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-US', { day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit' })}
          </time>
        </div>
        <p className="mt-3 max-h-72 overflow-y-auto whitespace-pre-wrap text-sm leading-6 text-slate-700 dark:text-slate-200 [scrollbar-width:thin]">
          {notification.body || notification.message || (isAr ? 'لا توجد تفاصيل إضافية.' : 'No additional details.')}
        </p>
        {hasLink && (
          <button
            type="button"
            onClick={followLink}
            className="mt-4 inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-2xl bg-[#007472] px-4 text-sm font-black text-white shadow transition hover:brightness-110"
          >
            {offerLink && <Ticket className="h-4 w-4" />}
            {linkLabel}
          </button>
        )}
        {!hasLink && onAction && (
          <button
            type="button"
            onClick={() => { onAction(); onClose(); }}
            className="mt-4 inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-2xl bg-[#007472] px-4 text-sm font-black text-white shadow transition hover:brightness-110"
          >
            {actionLabel || (isAr ? 'فتح الآن' : 'Open now')}
          </button>
        )}
      </div>
    </div>,
    document.body
  );
}
