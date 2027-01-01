// Cloudflare Pages advanced mode.
// 1. Canonical host enforcement: 301 any non-canonical host (quiz-space-app.pages.dev, apex quiz-space.live,
//    or any future alias) to https://www.quiz-space.live, preserving path and query string. Browsers re-attach
//    the #hash fragment across redirects, so hash routes (/#/join/..., /?quiz=...) survive the move.
// 2. Crawlable pages: "/" and the /legal/<page> routes are returned as 200 HTML with their own title,
//    description, canonical, Open Graph tags and a static text block inside #root (React replaces it on load),
//    so crawlers that do not run JavaScript still get real, distinct content.
// Everything else falls through to the static asset pipeline, which keeps applying public/_headers.
const CANONICAL_HOST = 'www.quiz-space.live';
const ORIGIN = `https://${CANONICAL_HOST}`;

const PAGES = {
  '/': {
    title: 'Quiz Space | منصة الاختبارات الذكية والتعلم التفاعلي',
    description: 'Quiz Space منصة اختبارات ذكية باللغة العربية تساعد الطلاب والمعلمين على إنشاء الاختبارات من النصوص والملفات، حلها، متابعة التقدم، ومشاركة التحديات التعليمية.',
    h1: 'تعلّم. نافس. تصدّر المدار.',
    body: 'Quiz Space يجمع الاختبارات والتحديات والجوائز في تجربة واحدة مصممة للطلاب والمعلمين. أنشئ اختبارات من النصوص والملفات بالذكاء الاصطناعي، تدرب، تابع تقدمك، وشارك التحديات مع أصدقائك. Quiz Space is an Arabic-first AI quiz maker and interactive learning platform for students and teachers.',
  },
  '/legal/terms': {
    title: 'شروط استخدام Quiz Space',
    description: 'شروط استخدام منصة Quiz Space لإنشاء الاختبارات والتعلم والمشاركة بأمان.',
    h1: 'شروط استخدام Quiz Space',
    body: 'Quiz Space Terms of Service: terms for creating, practicing and sharing educational quizzes on Quiz Space.',
  },
  '/legal/privacy': {
    title: 'سياسة الخصوصية | Quiz Space',
    description: 'تعرف على كيفية تعامل Quiz Space مع بيانات الحساب والاختبارات والملفات والصور.',
    h1: 'سياسة الخصوصية',
    body: 'Quiz Space Privacy Policy: how Quiz Space handles account, quiz, file and image data.',
  },
  '/legal/cookies': {
    title: 'سياسة ملفات الارتباط | Quiz Space',
    description: 'تعرف على استخدام ملفات الارتباط والتخزين المحلي داخل Quiz Space.',
    h1: 'سياسة ملفات الارتباط',
    body: 'Cookie and local storage policy: how Quiz Space uses cookies and local storage to support the product.',
  },
  '/legal/acceptable-use': {
    title: 'سياسة الاستخدام المقبول | Quiz Space',
    description: 'قواعد الاستخدام الآمن والمسؤول للمحتوى التعليمي والذكاء الاصطناعي في Quiz Space.',
    h1: 'سياسة الاستخدام المقبول',
    body: 'Acceptable use policy: rules for safe and responsible educational content and AI use on Quiz Space.',
  },
  '/legal/contact': {
    title: 'التواصل وطلبات البيانات | Quiz Space',
    description: 'تواصل مع فريق Quiz Space للدعم وطلبات الخصوصية والمحتوى والأمان.',
    h1: 'التواصل وطلبات البيانات',
    body: 'Contact Quiz Space for support, privacy, content and security requests.',
  },
  '/legal/portfolio': {
    title: 'عن مشروع Quiz Space | بورتفوليو يوسف بدوي',
    description: 'تعرف على مشروع Quiz Space ورؤيته في الجمع بين التعليم والذكاء الاصطناعي وتجارب التعلم الرقمية.',
    h1: 'عن مشروع Quiz Space',
    body: 'About Quiz Space: the vision of combining education, applied AI and digital learning experiences, by Youssef Badawy.',
  },
};

// Routes the app itself renders. A direct hit on one of these (for example /dashboard/billing, which used to
// fall through to the 404 page and show an empty redirect screen) must return the app shell so the router can
// read the tab from the pathname. Anything else still gets the real 404 page.
const APP_ROUTE_PREFIXES = new Set([
  'dashboard', 'quiz', 'quizzes', 'profile', 'creators', 'legal', 'offer', 'join', 'play',
  'create', 'main-content', 'apps',
]);
const APP_ROUTE_TABS = new Set([
  'landing', 'explore', 'quizzes', 'categories', 'community', 'classrooms', 'bookmarks', 'achievements', 'leaderboard',
  'analytics', 'billing', 'pricing', 'notifications', 'create', 'customization', 'aichat', 'whiteboard', 'my-quizzes', 'settings',
  'support', 'help', 'admin', 'store', 'rewards', 'offers', 'study-hub',
  'auth', 'login', 'signin', 'sign-in', 'register', 'signup',
]);

function isAppRoute(path) {
  const parts = path.split('/').filter(Boolean);
  if (parts.length === 0) return false;
  if (APP_ROUTE_PREFIXES.has(parts[0])) return true;
  return parts.length === 1 && APP_ROUTE_TABS.has(parts[0]);
}

const esc = value => value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function staticBlock(page, path) {
  const links = Object.entries(PAGES)
    .filter(([key]) => key !== path)
    .map(([key, value]) => `<li><a href="${ORIGIN}${key === '/' ? '/' : key}">${esc(value.h1)}</a></li>`)
    .join('');
  return `<div id="seo-static" style="position:absolute;left:-9999px;top:0;width:1px;height:1px;overflow:hidden"><main><h1>${esc(page.h1)}</h1><p>${esc(page.body)}</p><nav><ul>${links}</ul></nav></main></div>`;
}

async function renderPage(request, env, path) {
  const page = PAGES[path];
  const shellUrl = new URL(request.url);
  shellUrl.pathname = '/index.html';
  shellUrl.search = '';
  const shell = await env.ASSETS.fetch(new Request(shellUrl.toString(), { method: 'GET', headers: request.headers }));
  if (!shell.ok) return shell;
  const canonical = path === '/' ? `${ORIGIN}/` : `${ORIGIN}${path}`;
  const setContent = value => ({ element(el) { el.setAttribute('content', value); } });
  const rewritten = new HTMLRewriter()
    .on('title', { element(el) { el.setInnerContent(page.title); } })
    .on('meta[name="description"]', setContent(page.description))
    .on('meta[property="og:title"]', setContent(page.title))
    .on('meta[property="og:description"]', setContent(page.description))
    .on('meta[property="og:url"]', setContent(canonical))
    .on('meta[name="twitter:title"]', setContent(page.title))
    .on('meta[name="twitter:description"]', setContent(page.description))
    .on('link[rel="canonical"]', { element(el) { el.setAttribute('href', canonical); } })
    .on('div#root', { element(el) { el.prepend(staticBlock(page, path), { html: true }); } })
    .transform(shell);
  const headers = new Headers(rewritten.headers);
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.delete('Content-Length');
  return new Response(request.method === 'HEAD' ? null : rewritten.body, { status: 200, headers });
}

async function renderAppShell(request, env) {
  const shellUrl = new URL(request.url);
  shellUrl.pathname = '/index.html';
  shellUrl.search = '';
  const shell = await env.ASSETS.fetch(new Request(shellUrl.toString(), { method: 'GET', headers: request.headers }));
  if (!shell.ok) return shell;
  const headers = new Headers(shell.headers);
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.set('Cache-Control', 'no-cache, no-store, must-revalidate');
  headers.delete('Content-Length');
  return new Response(request.method === 'HEAD' ? null : shell.body, { status: 200, headers });
}

// A browser asking for a page sends Accept: text/html. A script, stylesheet, image or fetch call does not.
// Only a document request may fall back to the app shell, so a missing chunk still fails loudly instead of
// arriving as HTML that the browser cannot execute.
function isDocumentRequest(request) {
  const accept = request.headers.get('Accept') || '';
  return accept.indexOf('text/html') !== -1;
}

// /games is a route; /assets/index-abc.js is a file. Only a path with no file extension can be a route.
function looksLikeFile(path) {
  const last = path.split('/').filter(Boolean).pop() || '';
  return /\.[a-z0-9]+$/i.test(last);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const host = url.hostname.toLowerCase();
    if (host !== CANONICAL_HOST) {
      return new Response(null, {
        status: 301,
        headers: {
          Location: `https://${CANONICAL_HOST}${url.pathname}${url.search}`,
          'Cache-Control': 'public, max-age=3600',
        },
      });
    }
    if (host === CANONICAL_HOST && (request.method === 'GET' || request.method === 'HEAD')) {
      const path = url.pathname.length > 1 ? url.pathname.replace(/\/+$/, '') : url.pathname;
      if (Object.prototype.hasOwnProperty.call(PAGES, path)) {
        return renderPage(request, env, path);
      }
      if (isAppRoute(path)) {
        return renderAppShell(request, env);
      }
      const asset = await env.ASSETS.fetch(request);
      // A path that is not a real file and not in the route vocabulary is still one of the app's own
      // routes, or a member's stale link. Serve the shell so the router can answer, instead of the
      // dead redirect page. Missing files keep their 404.
      if (asset.status === 404 && isDocumentRequest(request) && !looksLikeFile(path)) {
        return renderAppShell(request, env);
      }
      return asset;
    }
    return env.ASSETS.fetch(request);
  },
};
