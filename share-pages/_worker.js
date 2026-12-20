import { ImageResponse } from 'workers-og';
import { LOGO, FONT_AR, FONT_LATIN } from './og-assets.js';

const APP_FALLBACK = 'https://www.quiz-space.live';
const SHARE_ORIGIN = 'https://quiz-space-share.pages.dev';
const SHARE_PATHS = new Set(['/share/quiz', '/share/quiz/', '/share/coupon', '/share/coupon/', '/share/result', '/share/result/']);
const IMAGE_PATHS = new Set(['/share/image', '/share/image/']);

function escapeHtml(value) {
  return String(value || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}
function isAllowedAppBase(value) {
  return /^https:\/\/(?:www\.)?quiz-space\.live(?:\/)?$|^https:\/\/quiz-space-app\.pages\.dev(?:\/)?$/i.test(value);
}
function getAppBase(url) {
  const requested = (url.searchParams.get('base') || '').trim().replace(/\/$/, '');
  return isAllowedAppBase(requested) ? requested : APP_FALLBACK;
}
function getLang(url) { return url.searchParams.get('lang') === 'en' ? 'en' : 'ar'; }
function cleanText(value, max = 120) {
  return String(value || '').replace(/[<>"'`\\]/g, '').replace(/\s+/g, ' ').trim().slice(0, max);
}
function kindOf(url) {
  if (url.pathname.startsWith('/share/coupon')) return 'coupon';
  if (url.pathname.startsWith('/share/result')) return 'result';
  if (url.pathname.startsWith('/share/image')) {
    const k = url.searchParams.get('kind');
    return ['quiz', 'coupon', 'result', 'site'].includes(k) ? k : 'quiz';
  }
  return 'quiz';
}

// English stays fully English; only the quiz title is shown exactly as given.
function copyFor(kind, lang, url) {
  const isAr = lang === 'ar';
  const title = cleanText(url.searchParams.get('title'), 120);
  const code = cleanText(url.searchParams.get('code'), 32).toUpperCase();
  const percent = cleanText(url.searchParams.get('percent'), 8).replace(/[^0-9.]/g, '');
  const score = cleanText(url.searchParams.get('score'), 16).replace(/[^0-9./%]/g, '');
  if (kind === 'coupon') return {
    badge: isAr ? 'خصم' : 'Discount',
    title: code || (isAr ? 'كود خصم خاص' : 'Special Discount Code'),
    subtitle: percent ? (isAr ? `وفّر ${percent}% على اشتراكك دلوقتي` : `Save ${percent}% on your subscription`)
      : (isAr ? 'وفّر على اشتراكك دلوقتي' : 'Save on your Quiz Space subscription'),
    cta: isAr ? 'استخدم الكود الآن' : 'Use the code now',
    pageTitle: isAr ? 'كود خصم Quiz Space' : 'Quiz Space discount code',
    description: isAr ? 'استخدم كود الخصم على اشتراكك في Quiz Space.' : 'Use this discount code on your Quiz Space subscription.',
  };
  if (kind === 'result') return {
    badge: isAr ? 'نتيجة' : 'Result',
    title: title || (isAr ? 'أنهيت التحدي' : 'Challenge Complete'),
    subtitle: score ? (isAr ? `نتيجتي ${score} — تقدر تعديها؟` : `I scored ${score} — can you beat it?`)
      : (isAr ? 'شارك نتيجتك وتحدى أصحابك' : 'Share your result and challenge friends'),
    cta: isAr ? 'العب من جديد' : 'Play again',
    pageTitle: `${title || (isAr ? 'نتيجة تحدي' : 'Challenge result')} | Quiz Space`,
    description: isAr ? 'شوف النتيجة وحل الاختبار وتحدى أصحابك على Quiz Space.' : 'See the result, take the quiz and challenge your friends on Quiz Space.',
  };
  if (kind === 'site') return {
    badge: isAr ? 'منصة الاختبارات' : 'Quiz platform',
    title: isAr ? 'اختبر معلوماتك' : 'Test Your Knowledge',
    subtitle: isAr ? 'أسئلة وتحديات يومية في كل المجالات' : 'Daily questions and challenges in every field',
    cta: isAr ? 'ابدأ التحدي الآن' : 'Start the challenge',
    pageTitle: 'Quiz Space',
    description: isAr ? 'أسئلة وتحديات يومية في كل المجالات على Quiz Space.' : 'Daily questions and challenges in every field on Quiz Space.',
  };
  return {
    badge: isAr ? 'اختبار' : 'Quiz',
    title: title || (isAr ? 'اختبار جديد' : 'A New Quiz'),
    subtitle: isAr ? 'اختبار جديد جاهز للتحدي' : 'A new quiz is ready for you',
    cta: isAr ? 'ابدأ الاختبار' : 'Start the quiz',
    pageTitle: `${title || (isAr ? 'اختبار تفاعلي جديد' : 'A new interactive quiz')} | Quiz Space`,
    description: isAr ? `حل «${title || 'الاختبار'}» الآن وشارك التحدي مع أصدقائك على Quiz Space.`
      : `Take “${title || 'this quiz'}” now and share the challenge with your friends on Quiz Space.`,
  };
}

function imageUrlFor(url, kind, lang) {
  const q = new URLSearchParams({ kind, lang });
  for (const key of ['title', 'code', 'percent', 'score']) {
    const v = cleanText(url.searchParams.get(key), key === 'title' ? 120 : 32);
    if (v) q.set(key, v);
  }
  return `${SHARE_ORIGIN}/share/image?${q.toString()}`;
}
function getCleanShareUrl(url) {
  const target = new URL(`${SHARE_ORIGIN}/share/${kindOf(url)}`);
  target.searchParams.set('lang', getLang(url));
  for (const key of ['quiz', 'title', 'challenge', 'code', 'percent', 'score']) {
    const value = url.searchParams.get(key);
    if (value) target.searchParams.set(key, cleanText(value, key === 'title' ? 120 : 64));
  }
  return target.href;
}
function getTargetAppUrl(url) {
  const appBase = getAppBase(url);
  const kind = kindOf(url);
  if (kind === 'coupon') return `${appBase}/#/subscriptions`;
  const quizId = encodeURIComponent(cleanText(url.searchParams.get('quiz'), 120));
  const challenge = url.searchParams.get('challenge') === 'true' || kind === 'result' ? '?challenge=true' : '';
  return quizId ? `${appBase}/#/quiz/${quizId}${challenge}` : `${appBase}/`;
}
function isSocialCrawler(request) {
  const userAgent = request.headers.get('User-Agent') || '';
  return /facebookexternalhit|facebot|twitterbot|linkedinbot|whatsapp|telegrambot|slackbot|discordbot|pinterest|googlebot|bingbot|crawler|spider|bot\b/i.test(userAgent);
}
function renderMetadataPage(url) {
  const lang = getLang(url); const isAr = lang === 'ar'; const kind = kindOf(url);
  const copy = copyFor(kind, lang, url);
  const target = getTargetAppUrl(url); const canonical = getCleanShareUrl(url);
  const imageUrl = imageUrlFor(url, kind, lang);
  const imageAlt = isAr ? `صورة مشاركة ${copy.title} على Quiz Space` : `Quiz Space share image for ${copy.title}`;
  const html = `<!doctype html><html lang="${lang}" dir="${isAr ? 'rtl' : 'ltr'}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${escapeHtml(copy.pageTitle)}</title><meta name="description" content="${escapeHtml(copy.description)}"><link rel="canonical" href="${escapeHtml(target)}"><meta property="og:type" content="website"><meta property="og:site_name" content="Quiz Space"><meta property="og:title" content="${escapeHtml(copy.pageTitle)}"><meta property="og:description" content="${escapeHtml(copy.description)}"><meta property="og:url" content="${escapeHtml(canonical)}"><meta property="og:image" content="${escapeHtml(imageUrl)}"><meta property="og:image:alt" content="${escapeHtml(imageAlt)}"><meta property="og:image:type" content="image/png"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta property="og:locale" content="${isAr ? 'ar_AR' : 'en_US'}"><meta name="twitter:card" content="summary_large_image"><meta name="twitter:title" content="${escapeHtml(copy.pageTitle)}"><meta name="twitter:description" content="${escapeHtml(copy.description)}"><meta name="twitter:image" content="${escapeHtml(imageUrl)}"><meta name="twitter:image:alt" content="${escapeHtml(imageAlt)}"><style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#00697d;color:#fff;font-family:Arial,sans-serif}main{text-align:center;padding:2rem}a{color:#ffb46b}</style></head><body><main><h1>${escapeHtml(copy.title)}</h1><p>${escapeHtml(copy.subtitle)}</p><a href="${escapeHtml(target)}">${escapeHtml(copy.cta)}</a></main><script>setTimeout(function(){location.replace(${JSON.stringify(target).replace(/</g, '\\u003c')});},250);</script></body></html>`;
  return new Response(html, { status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'public, max-age=300', 'X-Robots-Tag': 'index, follow' } });
}

// Satori has no bidi: Arabic words go in a reversed flex row, first word right.
function textBlock(text, style, rtl) {
  const words = escapeHtml(text).split(' ').filter(Boolean);
  return `<div style="display:flex;flex-wrap:wrap;flex-direction:${rtl ? 'row-reverse' : 'row'};gap:12px;${style}">${words.map((w) => `<span style="display:flex;">${w}</span>`).join('')}</div>`;
}
const fontBuffer = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)).buffer;
let fontsCache = null;
function fonts() {
  if (!fontsCache) fontsCache = [
    { name: 'CairoAr', data: fontBuffer(FONT_AR), weight: 800, style: 'normal' },
    { name: 'CairoLatin', data: fontBuffer(FONT_LATIN), weight: 800, style: 'normal' },
  ];
  return fontsCache;
}
async function renderShareImage(url) {
  const lang = getLang(url); const isAr = lang === 'ar'; const kind = kindOf(url);
  const copy = copyFor(kind, lang, url);
  const titleRtl = /[\u0600-\u06FF]/.test(copy.title);
  const titleSize = copy.title.length > 60 ? 40 : copy.title.length > 38 ? 48 : 58;
  const logo = `<img src="${LOGO}" width="500" height="500" style="object-fit:contain;" />`;
  const text = `<div style="display:flex;flex-direction:column;width:580px;align-items:${isAr ? 'flex-end' : 'flex-start'};">
      <div style="display:flex;font-size:42px;font-weight:800;">Quiz Space</div>
      <div style="display:flex;background:#00697d;border:2px solid #ffffff;border-radius:24px;padding:10px 24px;font-size:26px;line-height:1.5;margin-top:16px;">${escapeHtml(copy.badge)}</div>
      ${textBlock(copy.title, `font-size:${titleSize}px;font-weight:800;line-height:1.35;margin-top:26px;width:580px;justify-content:flex-start;`, titleRtl)}
      ${textBlock(copy.subtitle, 'font-size:30px;line-height:1.5;margin-top:18px;', isAr)}
      <div style="display:flex;background:#ff6b1a;border:3px solid #ffffff;border-radius:32px;padding:14px 32px;font-size:31px;font-weight:800;line-height:1.5;margin-top:auto;">${textBlock(copy.cta, '', isAr)}</div>
      <div style="display:flex;font-size:24px;margin-top:16px;">quiz-space.live</div>
    </div>`;
  const inner = isAr ? `${logo}<div style="display:flex;margin-left:30px;">${text}</div>`
    : `${text}<div style="display:flex;margin-left:30px;">${logo}</div>`;
  const html = `<div style="display:flex;width:1200px;height:630px;background:linear-gradient(120deg,#ff6b1a,#f29646 45%,#00697d);color:#ffffff;font-family:CairoAr,CairoLatin;padding:52px;">${inner}</div>`;
  const response = new ImageResponse(html, { width: 1200, height: 630, fonts: fonts() });
  const headers = new Headers(response.headers);
  headers.set('Cache-Control', 'public, max-age=86400, immutable');
  return new Response(response.body, { status: 200, headers });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/.well-known/assetlinks.json' && env?.ASSETS) {
      return env.ASSETS.fetch(request);
    }
    if (request.method !== 'GET') return new Response('Not found', { status: 404 });
    if (IMAGE_PATHS.has(url.pathname)) {
      try { return await renderShareImage(url); } catch (error) {
        console.warn('Share image render failed, serving static fallback:', error);
        return Response.redirect(`${APP_FALLBACK}/share/${kindOf(url)}-${getLang(url)}.png`, 302);
      }
    }
    if (!SHARE_PATHS.has(url.pathname)) return new Response('Not found', { status: 404 });
    if (!isSocialCrawler(request)) return Response.redirect(getTargetAppUrl(url), 302);
    return renderMetadataPage(url);
  },
};
