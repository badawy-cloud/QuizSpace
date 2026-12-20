import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const read = (file: string) => readFileSync(resolve(process.cwd(), file), 'utf8');
const shareModal = read('src/components/ShareModal.tsx');
const siteHtml = read('index.html');
const quizHtml = read('public/share/quiz.html');
const workerSource = read('worker/src/index.ts');
const shareService = read('worker/src/services/sharePageService.ts');
const originSource = read('src/lib/origin.ts');

describe('social sharing preview contract', () => {
  it('shares the quiz title in the deep link and social messages', () => {
    expect(shareModal).toContain('getPublicQuizShareUrl(quizId, quizTitle, isChallengeMode, lang)');
    expect(shareModal).toContain('api.whatsapp.com/send?text=');
    expect(shareModal).toContain('quizTitle');
    expect(shareModal).toContain('facebook.com/sharer/sharer.php?u=');
    expect(shareModal).toContain('&quote=${encodeURIComponent(shareText)}');
    expect(shareModal).toContain("getShareImageUrl('quiz', lang, { title: quizTitle })");
  });

  it('shares using the active app base and social targets', () => {
    expect(shareModal).toContain('getShareImageUrl');
    expect(shareModal).toContain('api.whatsapp.com/send?text=');
    expect(shareModal).toContain('facebook.com/sharer/sharer.php?u=');
  });

  it('keeps user-facing quiz links on the clean share host', () => {
    const shareStart = originSource.indexOf('export function getPublicQuizShareUrl');
    const shareEnd = originSource.indexOf('export function getApiUrl');
    const shareFunction = originSource.slice(shareStart, shareEnd);
    expect(shareFunction).toContain("const shareHost = 'https://quiz-space-share.pages.dev';");
    expect(shareFunction).toContain("return `${shareHost}/share/quiz?${query}`;");
    expect(shareFunction).not.toContain('workerBase');
    expect(shareFunction).toContain('Keep the AI Worker host private');
  });

  it('renders a crawler-readable dynamic quiz share page on the Worker', () => {
    expect(workerSource).toContain("const isPublicQuizShare = request.method === 'GET' && (path === '/share/quiz' || path === '/share/quiz/');");
    expect(workerSource).toContain('async function renderQuizSharePage');
    expect(workerSource).toContain('select=title,description&limit=1');
    expect(workerSource).toContain('og:title');
    expect(shareService).toContain('/share/image?kind=quiz');
    expect(workerSource).toContain('og:image');
    expect(workerSource).toContain('isAllowedShareBase');
  });

  it('provides crawler-readable image metadata for the site and static fallback share page', () => {
    expect(siteHtml).toContain('https://www.quiz-space.live/share/site-ar.png');
    expect(siteHtml).not.toContain('https://koomn1.github.io/quiz-space/share-card.jpg');
    expect(siteHtml).toContain('og:image:alt');
    expect(quizHtml).toContain('https://www.quiz-space.live/share/quiz-ar.png');
    expect(quizHtml).toContain('twitter:title');
    expect(quizHtml).toContain("params.get('title')");
  });
});
