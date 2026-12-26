import type { Env } from './platform';
import { rest, sendViaResend } from './notificationEmails';

/**
 * Member feedback: a bug, an idea or a note sent from inside the app.
 *
 * Two deliveries, on purpose. The row in Supabase is the archive (what was said, from which page,
 * by whom), and the email to the owner is the alert (he reads it on his phone). Either one landing
 * is a delivered message, so a missing table or a Resend hiccup never loses what a member wrote.
 */
export const FEEDBACK_KINDS = ['bug', 'idea', 'other'] as const;

/** The phone's own vocabulary, mapped to the archive's instead of being flattened to 'other'. */
export const KIND_ALIASES: Record<string, FeedbackKind> = {
  problem: 'bug',
  suggestion: 'idea',
  note: 'other',
};
export type FeedbackKind = (typeof FEEDBACK_KINDS)[number];

const KIND_LABEL: Record<FeedbackKind, string> = { bug: 'مشكلة', idea: 'اقتراح', other: 'ملاحظة' };

export interface FeedbackInput {
  kind?: unknown;
  message?: unknown;
  email?: unknown;
  url?: unknown;
  title?: unknown;
  /** The phone app's names for the same two fields; the web sends url/title. */
  pageUrl?: unknown;
  pageTitle?: unknown;
  viewport?: unknown;
  userAgent?: unknown;
  sentAt?: unknown;
  build?: unknown;
  /** Honeypot: a real member never fills this, a bot usually does. */
  company?: unknown;
}

export interface FeedbackRecord {
  kind: FeedbackKind;
  message: string;
  email: string;
  pageUrl: string;
  pageTitle: string;
  viewport: string;
  userAgent: string;
  sentAt: string;
  appBuild: string;
}

const clip = (value: unknown, max: number) => (typeof value === 'string' ? value.trim().slice(0, max) : '');

/** Only http(s) pages are kept: the link goes into an email and into a column. */
const safeUrl = (value: string) => {
  if (!value) return '';
  try {
    const url = new URL(value);
    return url.protocol === 'http:' || url.protocol === 'https:' ? url.toString().slice(0, 500) : '';
  } catch {
    return '';
  }
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type FeedbackValidation =
  | { ok: true; value: FeedbackRecord }
  | { ok: false; reason: 'spam' | 'empty' | 'email' };

export function validateFeedback(input: FeedbackInput): FeedbackValidation {
  if (clip(input.company, 200)) return { ok: false, reason: 'spam' };
  const message = clip(input.message, 2000);
  if (message.length < 3) return { ok: false, reason: 'empty' };
  const email = clip(input.email, 200);
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return { ok: false, reason: 'email' };
  const rawKind = clip(input.kind, 20);
  const kind = (FEEDBACK_KINDS as readonly string[]).includes(rawKind)
    ? (rawKind as FeedbackKind)
    : KIND_ALIASES[rawKind] ?? 'other';
  return {
    ok: true,
    value: {
      kind,
      message,
      email,
      // The web sends url/title; the app sends pageUrl/pageTitle. Both are kept.
      pageUrl: safeUrl(clip(input.url ?? input.pageUrl, 500)),
      pageTitle: clip(input.title ?? input.pageTitle, 200),
      viewport: clip(input.viewport, 40),
      userAgent: clip(input.userAgent, 400),
      sentAt: clip(input.sentAt, 40) || new Date().toISOString(),
      appBuild: clip(input.build, 40),
    },
  };
}

const escape = (value: string) =>
  value.replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch] as string));

export function renderFeedbackEmail(record: FeedbackRecord, userId: string) {
  const label = KIND_LABEL[record.kind];
  const subject = `${label}: ${record.message.slice(0, 60)}${record.message.length > 60 ? '…' : ''}`;
  const row = (name: string, value: string) =>
    value
      ? `<tr><td style="padding:5px 14px 5px 0;color:#6b8583;white-space:nowrap;font-size:13px">${name}</td><td style="padding:5px 0;color:#0b2b2a;font-size:13px;word-break:break-word">${escape(value)}</td></tr>`
      : '';
  const page = record.pageUrl
    ? `<a href="${escape(record.pageUrl)}" style="color:#007472;text-decoration:underline">${escape(record.pageUrl)}</a>`
    : '';
  const html = `<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:24px 12px;background:#f4f1ea;direction:rtl;font-family:Tahoma,'Segoe UI',Arial,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:20px;overflow:hidden">
<tr><td height="6" style="background:#EE8361;font-size:0;line-height:0">&nbsp;</td></tr>
<tr><td style="padding:22px 26px 6px"><div style="color:#EE8361;font-size:13px;font-weight:700">${escape(label)} من عضو</div>
<div style="color:#0b2b2a;font-size:17px;font-weight:700;padding-top:6px">Quiz Space</div></td></tr>
<tr><td style="padding:10px 26px 4px"><p style="margin:0;font-size:15px;line-height:1.9;color:#0b2b2a;white-space:pre-wrap">${escape(record.message)}</p></td></tr>
<tr><td style="padding:14px 26px 24px"><table style="border-collapse:collapse">${record.pageUrl ? `<tr><td style="padding:5px 14px 5px 0;color:#6b8583;font-size:13px;white-space:nowrap">الصفحة</td><td style="padding:5px 0;font-size:13px">${page}</td></tr>` : ''}${row('العنوان', record.pageTitle)}${row('الرد على', record.email)}${row('العضو', userId)}${row('الشاشة', record.viewport)}${row('المتصفح', record.userAgent)}${row('الإصدار', record.appBuild)}${row('الوقت', record.sentAt)}</table></td></tr>
</table></body></html>`;
  const text = `${label} من عضو\n\n${record.message}\n\nالصفحة: ${record.pageUrl || 'غير معروفة'}\nالعنوان: ${record.pageTitle}\nالرد على: ${record.email || 'لم يكتب بريدًا'}\nالعضو: ${userId}\nالشاشة: ${record.viewport}\nالمتصفح: ${record.userAgent}\nالإصدار: ${record.appBuild}\nالوقت: ${record.sentAt}`;
  return { subject, html, text };
}

/** Where a member's message lands: the support address the site itself publishes to members
 *  (src/lib/supportContact.ts:10 SUPPORT_EMAIL, shown on the support page, the contact footer, the
 *  error screen and the SEO block). The Worker's FEEDBACK_INBOX var overrides it if it ever moves. */
export const FEEDBACK_INBOX = 'youssefbadawy5002@gmail.com';

export async function storeFeedback(env: Env, userId: string, record: FeedbackRecord): Promise<boolean> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY) {
    // The one store failure that used to leave no trace at all: no key, no insert attempt, no log.
    console.error('feedback store skipped: SUPABASE_SERVICE_ROLE_KEY is not bound', { user_id: userId });
    return false;
  }
  try {
    const response = await rest(env, 'feedback_reports', {
      method: 'POST',
      headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({
        user_id: UUID.test(userId) ? userId : null,
        kind: record.kind,
        message: record.message,
        email: record.email || null,
        page_url: record.pageUrl || null,
        page_title: record.pageTitle || null,
        viewport: record.viewport || null,
        user_agent: record.userAgent || null,
        app_build: record.appBuild || null,
        sent_at: Number.isFinite(Date.parse(record.sentAt)) ? record.sentAt : new Date().toISOString(),
      }),
    });
    if (!response.ok) {
      // A member's message must never vanish without a trace: the status and the table's answer are
      // the only way to tell a missing table from a permissions problem after the fact.
      console.error('feedback store failed', { user_id: userId, status: response.status, body: (await response.text()).slice(0, 300) });
    }
    return response.ok;
  } catch (error) {
    console.error('feedback store threw', { user_id: userId, error: error instanceof Error ? error.message : String(error) });
    return false;
  }
}

export async function mailFeedback(env: Env, userId: string, record: FeedbackRecord): Promise<boolean> {
  if (!env.RESEND_API_KEY) return false;
  try {
    const { subject, html, text } = renderFeedbackEmail(record, userId);
    const response = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${env.RESEND_API_KEY}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: 'Quiz Space <noreply@quiz-space.live>',
        to: [env.FEEDBACK_INBOX || FEEDBACK_INBOX],
        reply_to: record.email || undefined,
        subject,
        html,
        text,
      }),
    });
    if (!response.ok) {
      // Resend says exactly why it refused - an unverified domain, a bad key, a blocked recipient - and
      // that answer is the difference between a diagnosis and a guess.
      console.error('feedback mail failed', { user_id: userId, status: response.status, body: (await response.text()).slice(0, 300) });
    }
    return response.ok;
  } catch (error) {
    console.error('feedback mail threw', { user_id: userId, error: error instanceof Error ? error.message : String(error) });
    return false;
  }
}

/** Store it and mail it. One of the two landing counts as delivered. */
export async function deliverFeedback(env: Env, userId: string, record: FeedbackRecord) {
  const stored = await storeFeedback(env, userId, record);
  const mailed = await mailFeedback(env, userId, record);
  return { stored, mailed };
}
