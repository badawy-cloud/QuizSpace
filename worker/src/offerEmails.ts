import type { Env } from './platform';
import { SITE_URL, esc, renderEmail, rest } from './notificationEmails';

const WORKER_ORIGIN = 'https://quiz-space-ai.yo01009950871.workers.dev';
const FROM = 'Quiz Space <noreply@quiz-space.live>';
const OFFER_WINDOW_HOURS = 48;
const BATCH = 100;

/**
 * The unsubscribe token is signed with its own secret when one is configured. The legacy derivation
 * from the service-role key stays as a fallback so every link already sitting in a mailbox keeps
 * working: rotating the key underneath a sent email would break it silently.
 */
async function signWith(secret: string, message: string) {
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(`unsub:${secret}`), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(message)));
  return [...sig].map(b => b.toString(16).padStart(2, '0')).join('').slice(0, 40);
}

async function hmac(env: Env, message: string) {
  return signWith(env.UNSUBSCRIBE_SECRET || env.SUPABASE_SERVICE_ROLE_KEY || '', message);
}

/** Constant-time compare: a plain !== leaks how many leading characters of a guess were right. */
function sameToken(a: string, b: string) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

async function tokenIsValid(env: Env, uid: string, token: string) {
  const candidates = [env.UNSUBSCRIBE_SECRET, env.SUPABASE_SERVICE_ROLE_KEY].filter(Boolean) as string[];
  for (const secret of candidates) {
    if (sameToken(token, await signWith(secret, uid))) return true;
  }
  return false;
}

export async function unsubscribeUrl(env: Env, uid: string) {
  return `${WORKER_ORIGIN}/unsubscribe?u=${encodeURIComponent(uid)}&t=${await hmac(env, uid)}`;
}

function page(title: string, message: string, status = 200) {
  const html = `<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title></head><body style="margin:0;background:#062c2b;font-family:Tahoma,Arial,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px"><div style="background:#fff;border-radius:24px;padding:32px 24px;max-width:420px;text-align:center"><div style="font-size:40px">${status === 200 ? '✅' : '⚠️'}</div><h1 style="font-size:21px;color:#0b2b2a">${esc(title)}</h1><p style="color:#33504e;line-height:1.9">${esc(message)}</p><a href="${SITE_URL}" style="background:#EE8361;color:#14100c;text-decoration:none;font-weight:700;padding:14px 32px;border-radius:14px;display:inline-block;margin-top:8px">افتح Quiz Space</a></div></body></html>`;
  return new Response(html, { status, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' } });
}

function confirmPage(action: string, uid: string, token: string) {
  const html = `<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>إيقاف إيميلات العروض</title></head><body style="margin:0;background:#062c2b;font-family:Tahoma,Arial,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px"><div style="background:#fff;border-radius:24px;padding:32px 24px;max-width:420px;text-align:center"><div style="font-size:40px">✉️</div><h1 style="font-size:21px;color:#0b2b2a">إيقاف إيميلات العروض</h1><p style="color:#33504e;line-height:1.9">اضغط الزر تحت وهنبعتلك إيميلات العروض تاني. باقي الإشعارات (نتيجة اختبار، إلخ) مش هتتأثر.</p><form method="POST" action="${esc(action)}"><input type="hidden" name="u" value="${esc(uid)}"><input type="hidden" name="t" value="${esc(token)}"><button type="submit" style="background:#EE8361;color:#14100c;border:0;font-weight:700;padding:14px 32px;border-radius:14px;font-size:16px;cursor:pointer;margin-top:8px">أوقف إيميلات العروض</button></form><p style="color:#7a9391;font-size:13px;margin-top:16px">لو مكنتش أنت اللي فتحت الرابط، اقفله ومفيش حاجة هتتغير.</p></div></body></html>`;
  return new Response(html, { status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' } });
}

/**
 * Unsubscribe from offer emails. A GET only shows a confirmation page: mail scanners and link
 * previewers open every link in a message, and a GET that changed the row meant a student's offer
 * emails could be switched off by a security appliance that never showed them the page. The POST -
 * from the button, or from a mail client's List-Unsubscribe-Post one-click - is what writes.
 */
export async function handleUnsubscribe(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const uid = url.searchParams.get('u') || '';
  const token = url.searchParams.get('t') || '';
  if (!uid || !env.SUPABASE_SERVICE_ROLE_KEY || !(await tokenIsValid(env, uid, token))) {
    return page('الرابط غير صالح', 'الرابط منتهي أو غير صحيح. تقدر توقف إيميلات العروض من إعدادات الإشعارات في حسابك.', 400);
  }
  if (request.method !== 'POST') {
    return confirmPage(`${WORKER_ORIGIN}/unsubscribe`, uid, token);
  }
  const response = await rest(env, 'user_notification_preferences?on_conflict=user_id', {
    method: 'POST',
    headers: { Prefer: 'resolution=merge-duplicates,return=minimal' },
    body: JSON.stringify({ user_id: uid, offer_emails: false, updated_at: new Date().toISOString() }),
  });
  if (!response.ok) return page('حصلت مشكلة', 'ما قدرناش نحدّث إعدادك دلوقتي. جرّب بعد شوية.', 500);
  return page('اتوقفت إيميلات العروض', 'مش هتوصلك إيميلات العروض تاني. تقدر ترجّعها أي وقت من إعدادات الإشعارات.');
}

type Offer = { id: string; slug: string; title_ar: string | null; title_en: string | null; body_ar: string | null; image_url: string | null; coupon_id: string | null; status: string };

export function renderOfferEmail(offer: Offer, unsubscribe: string, discount?: number | null) {
  const title = (offer.title_ar || offer.title_en || 'عرض جديد').slice(0, 120);
  const raw = (offer.body_ar || '').replace(/\s+\n/g, '\n').trim().slice(0, 600);
  const body = esc(raw).replace(/\n/g, '<br>');
  const discountLine = discount ? `<div style="display:inline-block;margin:0 0 12px;background:#fdeee8;color:#14100c;border:2px dashed #EE8361;border-radius:12px;padding:8px 18px;font-weight:700">خصم ${Number(discount)}%</div><br>` : '';
  return {
    subject: title,
    html: renderEmail({
      icon: '🎁',
      title,
      body: `${discountLine}${body || 'فيه عرض جديد على Quiz Space. افتحه وشوف التفاصيل.'}`,
      buttonText: 'شوف العرض',
      buttonUrl: `${SITE_URL}/#/offer/${encodeURIComponent(offer.slug)}`,
      imageUrl: offer.image_url || undefined,
      footer: `وصلتك الرسالة دي لأنك مشترك في عروض Quiz Space.<br><a href="${esc(unsubscribe)}" style="color:#ffffff;text-decoration:underline">إيقاف إيميلات العروض</a>`,
    }),
  };
}

/** Cron: emails newly published offers. Safe by default: nobody gets mail unless broadcast is on or the user id is allow-listed. */
export async function sendOfferEmails(env: Env, now = Date.now()): Promise<number> {
  if (!env.RESEND_API_KEY || !env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_URL.includes('placeholder')) return 0;
  const broadcast = env.OFFER_EMAIL_BROADCAST === '1';
  const testUids = (env.OFFER_EMAIL_TEST_UIDS || '').split(',').map(v => v.trim()).filter(Boolean);
  if (!broadcast && !testUids.length) return 0;
  // Window, on purpose: only offers whose notified_at (published) or created_at (draft preview) falls
  // inside the last OFFER_WINDOW_HOURS (48h) are picked up. An offer published outside that window is
  // never emailed, and a newly published offer goes out on the next cron run (up to 15 minutes later).
  const since = new Date(now - OFFER_WINDOW_HOURS * 3_600_000).toISOString();
  const select = 'id,slug,title_ar,title_en,body_ar,image_url,coupon_id,status';
  const published = broadcast
    ? await (await rest(env, `offers?select=${select}&status=eq.published&notified_at=gte.${encodeURIComponent(since)}&limit=5`)).json() as Offer[]
    : [];
  // Draft offers whose slug starts with email-test- are previews: they only ever go to the allow-list.
  const previews = await (await rest(env, `offers?select=${select}&status=eq.draft&slug=like.email-test-*&created_at=gte.${encodeURIComponent(since)}&limit=3`)).json() as Offer[];
  const maxRun = Math.max(1, Math.min(500, Number(env.OFFER_EMAIL_MAX_PER_RUN) || 80));
  let budget = maxRun;
  let sent = 0;
  for (const offer of [...published, ...previews]) {
    if (budget <= 0) break;
    const everyone = offer.status === 'published' && broadcast;
    if (!everyone && !testUids.length) continue;
    // PostgREST caps a response at its max-rows setting, so a single limit=5000 silently truncated
    // the broadcast list. Page through instead, and stop at the run budget.
    const users: Array<{ uid: string; email: string | null }> = [];
    if (everyone) {
      const pageSize = 1000;
      const maxUsers = Math.max(budget, pageSize);
      for (let offset = 0; offset < maxUsers; offset += pageSize) {
        const pageRows = await (await rest(env, `users?select=uid,email&email=not.is.null&order=created_at.asc&limit=${pageSize}&offset=${offset}`)).json() as Array<{ uid: string; email: string | null }>;
        if (!Array.isArray(pageRows) || !pageRows.length) break;
        users.push(...pageRows);
        if (pageRows.length < pageSize) break;
      }
    } else {
      users.push(...await (await rest(env, `users?select=uid,email&uid=in.(${testUids.map(encodeURIComponent).join(',')})`)).json() as Array<{ uid: string; email: string | null }>);
    }
    if (!users.length) continue;
    const ids = users.map(u => u.uid);
    const [prefs, done] = await Promise.all([
      (async () => { const r: Array<{ user_id: string; offer_emails: boolean }> = []; for (let i = 0; i < ids.length; i += 200) r.push(...await (await rest(env, `user_notification_preferences?select=user_id,offer_emails&offer_emails=eq.false&user_id=in.(${ids.slice(i, i + 200).map(encodeURIComponent).join(',')})`)).json() as typeof r); return r; })(),
      (async () => { const r: Array<{ user_id: string }> = []; for (let i = 0; i < ids.length; i += 200) r.push(...await (await rest(env, `notification_email_log?select=user_id&kind=eq.offer&ref_id=eq.${encodeURIComponent(offer.id)}&user_id=in.(${ids.slice(i, i + 200).map(encodeURIComponent).join(',')})`)).json() as typeof r); return r; })(),
    ]);
    const off = new Set(prefs.map(p => p.user_id));
    const sentBefore = new Set(done.map(d => d.user_id));
    const todo = users.filter(u => u.email && !off.has(u.uid) && !sentBefore.has(u.uid)).slice(0, budget);
    if (!todo.length) continue;
    let discount: number | null = null;
    if (offer.coupon_id) {
      const c = await (await rest(env, `coupon_codes?select=discount_percent,is_active&id=eq.${encodeURIComponent(offer.coupon_id)}&limit=1`)).json() as Array<{ discount_percent?: number; is_active?: boolean }>;
      if (c[0]?.is_active !== false) discount = c[0]?.discount_percent ?? null;
    }
    for (let i = 0; i < todo.length; i += BATCH) {
      const chunk = todo.slice(i, i + BATCH);
      // Claim the whole chunk first (ignore duplicates) so an overlapping cron cannot send the same offer twice.
      const claimRes = await rest(env, 'notification_email_log?on_conflict=user_id,kind,ref_id', {
        method: 'POST',
        headers: { Prefer: 'resolution=ignore-duplicates,return=representation' },
        body: JSON.stringify(chunk.map(u => ({ user_id: u.uid, kind: 'offer', ref_id: offer.id }))),
      });
      const claimed = new Set((await claimRes.json() as Array<{ user_id: string }>).map(r => r.user_id));
      const mine = chunk.filter(u => claimed.has(u.uid));
      if (!mine.length) continue;
      const messages = await Promise.all(mine.map(async u => {
        const unsub = await unsubscribeUrl(env, u.uid);
        const mail = renderOfferEmail(offer, unsub, discount);
        return { from: FROM, to: [u.email as string], subject: mail.subject, html: mail.html, headers: { 'List-Unsubscribe': `<${unsub}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' } };
      }));
      const res = await fetch('https://api.resend.com/emails/batch', { method: 'POST', headers: { Authorization: `Bearer ${env.RESEND_API_KEY}`, 'Content-Type': 'application/json' }, body: JSON.stringify(messages) });
      if (!res.ok) {
        // Nothing was sent: free the claims so the next run retries.
        await rest(env, `notification_email_log?kind=eq.offer&ref_id=eq.${encodeURIComponent(offer.id)}&user_id=in.(${mine.map(u => encodeURIComponent(u.uid)).join(',')})`, { method: 'DELETE' });
        console.error('Offer batch failed', res.status);
        return sent;
      }
      sent += mine.length;
      budget -= mine.length;
    }
  }
  return sent;
}
