import type { Env } from './platform';
import { apiFailureFrom } from './apiFailure';

const SITE = 'https://www.quiz-space.live';
const FROM = 'Quiz Space <noreply@quiz-space.live>';
export const SITE_URL = SITE;
export const NEW_QUIZ_WINDOW_MINUTES = 90;
export const WEEKLY_MIN_GAP_DAYS = 6;

export function esc(value: string) {
  return value.replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch] as string));
}

/** Branded, RTL, email-safe layout shared by the feature emails. */
export function renderEmail(opts: { icon: string; title: string; body: string; buttonText: string; buttonUrl: string; note?: string; secondary?: { text: string; url: string }; footer?: string; imageUrl?: string }) {
  const btn = (url: string, text: string) => `<a href="${esc(url)}" style="background:#EE8361;color:#14100c;text-decoration:none;font-weight:700;font-size:17px;padding:16px 40px;border-radius:14px;display:inline-block;border:2px solid #EE8361">${esc(text)}</a>`;
  return `<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#062c2b;direction:rtl;font-family:Tahoma,'Segoe UI',Arial,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="#062c2b" style="background:#062c2b;background-image:linear-gradient(160deg,#04201f 0%,#007472 55%,#2AC3BB 120%)"><tr><td align="center" style="padding:32px 14px">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:540px">
<tr><td align="center" style="padding:0 0 18px"><img src="${SITE}/brand/quizspace-email-logo.png" width="76" height="76" alt="Quiz Space" style="display:block;border-radius:20px;margin:0 auto 10px"><div style="color:#ffffff;font-size:24px;font-weight:700">Quiz Space</div><div style="color:#bfe9e6;font-size:13px;padding-top:4px">تعلّم أذكى، خطوة بخطوة</div></td></tr>
<tr><td><table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="#ffffff" style="background:#ffffff;border-radius:24px;overflow:hidden">
<tr><td height="8" bgcolor="#EE8361" style="background:#EE8361;background-image:linear-gradient(90deg,#007472,#2AC3BB,#EE8361);font-size:0;line-height:0">&nbsp;</td></tr>
${opts.imageUrl ? `<tr><td style="padding:0"><img src="${esc(opts.imageUrl)}" width="540" alt="" style="display:block;width:100%;height:auto;border:0"></td></tr>` : ''}<tr><td align="center" style="padding:30px 28px 4px"><div style="width:72px;height:72px;line-height:72px;border-radius:36px;background:#e3f4f2;font-size:34px;text-align:center;margin:0 auto">${opts.icon}</div></td></tr>
<tr><td align="center" style="padding:14px 28px 6px"><h1 style="margin:0;font-size:23px;line-height:1.5;color:#0b2b2a">${esc(opts.title)}</h1></td></tr>
<tr><td style="padding:6px 32px 22px;text-align:center;font-size:15px;line-height:2;color:#33504e">${opts.body}</td></tr>
<tr><td align="center" style="padding:6px 28px 26px">${btn(opts.buttonUrl, opts.buttonText)}${opts.secondary ? `<div style="padding-top:12px"><a href="${esc(opts.secondary.url)}" style="background:#ffffff;color:#007472;text-decoration:none;font-weight:700;font-size:14px;padding:11px 22px;border-radius:12px;display:inline-block;border:2px solid #007472">${esc(opts.secondary.text)}</a></div>` : ''}</td></tr>
<tr><td style="padding:0 28px 24px;text-align:center;font-size:12px;line-height:1.9;color:#6b8583">${opts.note || ''}</td></tr>
</table></td></tr>
<tr><td align="center" style="padding:18px 10px 0;font-size:12px;line-height:1.8;color:#bfe9e6">${opts.footer || `بتوصلك الرسالة دي لأن إشعارات البريد مفعّلة في حسابك.<br>تقدر توقفها من <a href="${SITE}/#/dashboard/settings?tab=settings" style="color:#ffffff;text-decoration:underline">إعدادات الإشعارات</a>.`}</td></tr>
</table></td></tr></table></body></html>`;
}

export async function rest(env: Env, path: string, init: RequestInit = {}) {
  const key = env.SUPABASE_SERVICE_ROLE_KEY as string;
  return fetch(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', ...(init.headers || {}) },
  });
}

export async function sendViaResend(env: Env, to: string, subject: string, html: string) {
  const response = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${env.RESEND_API_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ from: FROM, to: [to], subject, html }),
  });
  if (!response.ok) throw new Error(`Resend ${response.status}`);
}

/** Claims the (user, kind, ref) slot first so a retry or overlapping cron never sends twice. */
async function claim(env: Env, userId: string, kind: string, refId: string, meta?: Record<string, unknown>) {
  const response = await rest(env, 'notification_email_log', {
    method: 'POST',
    headers: { Prefer: 'return=minimal' },
    body: JSON.stringify(meta ? { user_id: userId, kind, ref_id: refId, meta } : { user_id: userId, kind, ref_id: refId }),
  });
  if (response.status === 409) return false;
  if (!response.ok) throw new Error(await apiFailureFrom('notification_email_log write failed', response));
  return true;
}

async function release(env: Env, userId: string, kind: string, refId: string) {
  await rest(env, `notification_email_log?user_id=eq.${encodeURIComponent(userId)}&kind=eq.${kind}&ref_id=eq.${encodeURIComponent(refId)}`, { method: 'DELETE' });
}

type UserRow = { uid: string; email?: string | null; name?: string | null; xp?: number | null };

async function loadUsers(env: Env, ids: string[]) {
  if (!ids.length) return new Map<string, UserRow>();
  const rows = await (await rest(env, `users?select=uid,email,name,xp&uid=in.(${ids.map(encodeURIComponent).join(',')})`)).json() as UserRow[];
  return new Map(rows.map(row => [row.uid, row]));
}

/** Email-alerts default to on; only an explicit false opts out. */
async function emailAlertsEnabled(env: Env, ids: string[]) {
  const rows = await (await rest(env, `user_notification_preferences?select=user_id,email_alerts&user_id=in.(${ids.map(encodeURIComponent).join(',')})`)).json() as Array<{ user_id: string; email_alerts: boolean }>;
  const off = new Set(rows.filter(row => row.email_alerts === false).map(row => row.user_id));
  return (id: string) => !off.has(id);
}

export async function sendNewQuizEmails(env: Env, now = Date.now()): Promise<number> {
  const since = new Date(now - NEW_QUIZ_WINDOW_MINUTES * 60_000).toISOString();
  const quizzes = await (await rest(env, `quizzes?select=id,title,creator_id&created_at=gte.${encodeURIComponent(since)}&classroom_id=is.null&limit=50`)).json() as Array<{ id: string; title: string; creator_id: string }>;
  if (!quizzes.length) return 0;
  const ids = [...new Set(quizzes.map(q => q.creator_id))];
  const [users, allowed] = await Promise.all([loadUsers(env, ids), emailAlertsEnabled(env, ids)]);
  let sent = 0;
  for (const quiz of quizzes) {
    const user = users.get(quiz.creator_id);
    if (!user?.email || !allowed(quiz.creator_id)) continue;
    if (!(await claim(env, quiz.creator_id, 'new_quiz', quiz.id))) continue;
    try {
      const html = renderEmail({
        icon: '🎉',
        title: 'اختبارك اتنشر',
        body: `اختبار <b>${esc(quiz.title || '')}</b> بقى جاهز دلوقتي. شاركه مع طلابك أو أصحابك وتابع النتائج.`,
        buttonText: 'افتح الاختبار',
        buttonUrl: `${SITE}/#/quiz/${encodeURIComponent(quiz.id)}`,
      });
      await sendViaResend(env, user.email, 'اختبارك اتنشر على Quiz Space', html);
      sent += 1;
    } catch (error) {
      await release(env, quiz.creator_id, 'new_quiz', quiz.id);
      console.error('New quiz email failed', error);
    }
  }
  return sent;
}

type Completion = { quiz_id: string; score: number | null; total_questions: number | null; created_at: string };

const DAY_LABELS = ['أحد', 'اثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت'];

/** Pure: turns a week of completions into the numbers and the 7-day bar data the email shows. */
export function summarizeWeek(rows: Completion[], now: number) {
  const solved = rows.length;
  const pct = rows.filter(r => r.total_questions && r.score != null).map(r => (Number(r.score) / Number(r.total_questions)) * 100);
  const avg = pct.length ? Math.round(pct.reduce((a, b) => a + b, 0) / pct.length) : null;
  const days = Array.from({ length: 7 }, (_, i) => {
    const start = new Date(now - (6 - i) * 86_400_000);
    const key = start.toISOString().slice(0, 10);
    return { key, label: DAY_LABELS[start.getUTCDay()], count: rows.filter(r => r.created_at.slice(0, 10) === key).length };
  });
  const last = [...rows].sort((a, b) => b.created_at.localeCompare(a.created_at))[0];
  return { solved, avg, days, lastQuizId: last?.quiz_id };
}

/** Email-safe bar chart: table cells with fixed heights, no images or scripts. */
export function renderBars(days: Array<{ label: string; count: number }>) {
  const max = Math.max(1, ...days.map(d => d.count));
  const cells = days.map(d => {
    const h = d.count ? Math.max(8, Math.round((d.count / max) * 70)) : 3;
    return `<td align="center" valign="bottom" style="padding:0 3px;width:14%"><div style="font-size:11px;color:#33504e;padding-bottom:3px">${d.count || ''}</div><div style="height:${h}px;background:${d.count ? '#EE8361' : '#d6e6e4'};border-radius:6px 6px 2px 2px;font-size:0;line-height:0">&nbsp;</div><div style="font-size:11px;color:#6b8583;padding-top:5px">${d.label}</div></td>`;
  }).join('');
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:6px 0 0"><tr>${cells}</tr></table>`;
}

function statCell(value: string, label: string) {
  return `<td align="center" width="33%" style="padding:6px 4px"><div style="background:#f1f9f8;border-radius:14px;padding:12px 4px"><div style="font-size:22px;font-weight:700;color:#007472">${value}</div><div style="font-size:11px;color:#6b8583;padding-top:2px">${label}</div></div></td>`;
}

async function weeklyStats(env: Env, id: string, user: UserRow, now: number) {
  const weekStart = new Date(now - 7 * 86_400_000).toISOString();
  const [compRes, streakRes, rankRes, prevRes] = await Promise.all([
    rest(env, `completions?select=quiz_id,score,total_questions,created_at&taker_id=eq.${encodeURIComponent(id)}&created_at=gte.${encodeURIComponent(weekStart)}&order=created_at.desc&limit=500`),
    rest(env, `user_streaks?select=current_streak,longest_streak&user_id=eq.${encodeURIComponent(id)}&limit=1`),
    rest(env, `users?select=uid&xp=gt.${Number(user.xp || 0)}&limit=1`, { headers: { Prefer: 'count=exact' } }),
    rest(env, `notification_email_log?select=meta&user_id=eq.${encodeURIComponent(id)}&kind=eq.weekly_report&order=sent_at.desc&limit=1`),
  ]);
  const completions = compRes.ok ? await compRes.json() as Completion[] : [];
  const streakRows = streakRes.ok ? await streakRes.json() as Array<{ current_streak?: number; longest_streak?: number }> : [];
  const total = Number((rankRes.headers.get('content-range') || '').split('/')[1]);
  const rank = Number.isFinite(total) ? total + 1 : null;
  const prevRows = prevRes.ok ? await prevRes.json() as Array<{ meta?: { rank?: number } | null }> : [];
  const prevRank = prevRows[0]?.meta?.rank ?? null;
  return { ...summarizeWeek(completions, now), longest: Math.max(streakRows[0]?.longest_streak || 0, streakRows[0]?.current_streak || 0), rank, prevRank };
}

export async function sendWeeklyReports(env: Env, now = Date.now()): Promise<number> {
  const opted = await (await rest(env, 'user_notification_preferences?select=user_id&weekly_reports=eq.true&limit=500')).json() as Array<{ user_id: string }>;
  if (!opted.length) return 0;
  const ids = opted.map(row => row.user_id);
  const gapSince = new Date(now - WEEKLY_MIN_GAP_DAYS * 86_400_000).toISOString();
  const recent = await (await rest(env, `notification_email_log?select=user_id&kind=eq.weekly_report&sent_at=gte.${encodeURIComponent(gapSince)}&user_id=in.(${ids.map(encodeURIComponent).join(',')})`)).json() as Array<{ user_id: string }>;
  const skip = new Set(recent.map(row => row.user_id));
  const todo = ids.filter(id => !skip.has(id));
  if (!todo.length) return 0;
  const users = await loadUsers(env, todo);
  const weekKey = new Date(now).toISOString().slice(0, 10);
  let sent = 0;
  for (const id of todo) {
    const user = users.get(id);
    if (!user?.email) continue;
    let stats;
    try { stats = await weeklyStats(env, id, user, now); } catch (error) { console.error('Weekly stats failed', error); continue; }
    if (!(await claim(env, id, 'weekly_report', weekKey, { rank: stats.rank }))) continue;
    try {
      const diff = stats.rank != null && stats.prevRank != null ? stats.prevRank - stats.rank : null;
      const rankSub = diff == null ? 'ترتيبك الحالي' : diff > 0 ? `ترتيبك (طلعت ${diff})` : diff < 0 ? `ترتيبك (نزلت ${-diff})` : 'ترتيبك (زي الأسبوع اللي فات)';
      const stat = (v: string | number | null, l: string) => statCell(v == null ? '-' : String(v), l);
      const body = `<div style="font-size:15px;color:#33504e">${stats.solved ? `حليت <b>${stats.solved}</b> ${stats.solved === 1 ? 'اختبار' : 'اختبارات'} الأسبوع ده. كمّل على نفس الحماس.` : 'الأسبوع ده ما حليتش اختبارات. دقايق قليلة النهارده كفاية ترجع للسكة.'}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:16px 0 4px"><tr>${stat(stats.solved, 'اختبارات اتحلت')}${stat(stats.avg == null ? null : `${stats.avg}%`, 'متوسط الدرجات')}${stat(Number(user.xp || 0), 'نقاط XP')}</tr><tr>${stat(stats.rank == null ? null : `#${stats.rank}`, rankSub)}${stat(stats.longest, 'أطول سلسلة أيام')}${stat(stats.days.filter(d => d.count).length, 'أيام نشطة')}</tr></table>
<div style="font-size:13px;color:#33504e;padding-top:10px">نشاطك خلال آخر 7 أيام</div>${renderBars(stats.days)}`;
      const html = renderEmail({
        icon: '📊',
        title: 'تقريرك الأسبوعي',
        body,
        buttonText: stats.lastQuizId ? 'كمّل من حيث وقفت' : 'ابدأ اختبار جديد',
        buttonUrl: stats.lastQuizId ? `${SITE}/#/quiz/${encodeURIComponent(stats.lastQuizId)}` : SITE,
        secondary: { text: 'افتح Quiz Space', url: SITE },
      });
      await sendViaResend(env, user.email, 'تقريرك الأسبوعي من Quiz Space', html);
      sent += 1;
    } catch (error) {
      await release(env, id, 'weekly_report', weekKey);
      console.error('Weekly report failed', error);
    }
  }
  return sent;
}

/** Cron entry. Does nothing until the Resend key and service role are configured. */
export async function sendNotificationEmails(env: Env): Promise<void> {
  if (!env.RESEND_API_KEY || !env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_URL.includes('placeholder')) return;
  await sendNewQuizEmails(env);
  await sendWeeklyReports(env);
}
