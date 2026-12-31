import React, { useState } from 'react';
import { Check, Copy, Download } from 'lucide-react';
import { downloadUrlAsFile, fileExtension, safeFileName } from '../../lib/cosmoFile';
import { CosmoPalette } from './CosmoPalette';
import { CosmoAudioPlayer } from './CosmoAudioPlayer';
import { isAudioUrl } from '../../lib/cosmoAudio';
import { CosmoDailyLimitState, CosmoPdfCard, isPdfUrl, parseDailyLimit } from './CosmoReplyCards';

const ACCENT = '#007472';

/* ─── Markdown parser with Mac-style code blocks & rich tables ─── */
/**
 * Inline markdown for one line of a reply. The markers the model writes are not always tidy: bold can wrap a phrase
 * the user's width puts on two lines, a closing ** goes missing, and a multiplication sign sits inside the bold. A
 * pattern that only accepts /^\*\*[^*]+\*\*$/ leaves those asterisks on screen, which is what the user saw in a
 * bubble that read **...** instead of bold. So the scan takes each marker in turn, allows anything but the closing
 * marker inside it, and drops a ** that never closes rather than printing it.
 */
// `==نص==` is the one colour mark Cosmo is told to use: a key term or a result the eye should land on first.
const INLINE_TOKEN = /(`[^`]+`)|(!\[[^\]]*\]\([^)]+\))|(\[[^\]]+\]\([^)]+\))|(https?:\/\/[^\s<>()[\]{}"']+)|(\*\*\*(?=[^*\s])[\s\S]*?[^\s*]\*\*\*)|(\*\*(?=[^*\s])[\s\S]*?[^\s*]\*\*)|(==(?=[^=\s])[\s\S]*?[^\s=]==)|(~~(?=[^~\s])[\s\S]*?[^\s~]~~)|(\*(?=[^*\s])[^*\s](?:[^*]*?[^\s*])?\*)|(_(?=[^_\s])[^_\s](?:[^_]*?[^\s_])?_)/g;

/** Only destinations a reply may actually send the reader to. A model-written
 *  `javascript:`/`data:` href renders as its label text, never as a live link. */
export function safeCosmoHref(href: string): string | null {
  const trimmed = href.trim();
  if (trimmed.startsWith('/') || trimmed.startsWith('#')) return trimmed;
  try {
    const url = new URL(trimmed);
    return ['http:', 'https:', 'mailto:'].includes(url.protocol) ? trimmed : null;
  } catch {
    return null;
  }
}

/** A ** with no partner is a stray marker, not text: drop it instead of showing it. */
const stripStrayBoldMarkers = (text: string) => text.replace(/\*\*/g, '');

function CosmoLink({ href, label, theme }: { href: string; label: string; theme: CosmoPalette }) {
  const isInternal = href.startsWith('/') || href.startsWith('#');
  return (
    <a
      href={href}
      target={isInternal ? undefined : '_blank'}
      rel={isInternal ? undefined : 'noreferrer noopener'}
      className="select-text font-semibold underline decoration-2 underline-offset-4 [overflow-wrap:anywhere] transition-colors duration-150 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] focus-visible:ring-offset-2"
      style={{ color: theme.IS_DARK ? '#2AC3BB' : '#007472' }}
    >
      <bdi dir="auto">{label}</bdi>
    </a>
  );
}

/** A player for a sound file, and the plain link when the file will not play. */
function CosmoAudioLink({ href, label, theme }: { href: string; label: string; theme: CosmoPalette }) {
  const [unplayable, setUnplayable] = React.useState(false);
  // Even unplayable, the signed link itself is never printed: the member gets a download button.
  if (unplayable) return (
    <button type="button" onClick={() => void downloadUrlAsFile(href, safeFileName(label && !/^https?:\/\//i.test(label) ? label : 'رسالة صوتية', fileExtension(href, 'mp3')))}
      className="inline-flex min-h-11 items-center gap-1.5 rounded-full px-4 py-2 text-xs font-bold text-white"
      style={{ background: theme.IS_DARK ? '#2AC3BB' : '#007472' }}>
      <Download size={14} aria-hidden /> تنزيل الرسالة الصوتية
    </button>
  );
  return <CosmoAudioPlayer src={href} theme={theme} onUnplayable={() => setUnplayable(true)} />;
}

/** A markdown image only renders in place when its destination is plainly an image:
 *  https (or an internal path) with an image extension. Anything else — http, data:,
 *  javascript:, a page link dressed as an image — stays a link or label text. */
export function safeCosmoImageSrc(href: string): string | null {
  const trimmed = href.trim();
  if (!(trimmed.startsWith('/') && !trimmed.startsWith('//')) && !/^https:\/\//i.test(trimmed)) return null;
  try {
    const url = new URL(trimmed, 'https://quiz-space.live');
    return /\.(?:png|jpe?g|gif|webp|avif)$/i.test(url.pathname) ? trimmed : null;
  } catch {
    return null;
  }
}

/** A small square image where the reply put it; a dead one falls back to its label as a link. */
function CosmoInlineImage({ src, alt, theme }: { src: string; alt: string; theme: CosmoPalette }) {
  const [failed, setFailed] = React.useState(false);
  if (failed) return <CosmoLink href={src} label={alt || 'صورة'} theme={theme} />;
  return (
    <img
      src={src}
      alt={alt}
      loading="lazy"
      referrerPolicy="no-referrer"
      onError={() => setFailed(true)}
      className="my-2 block aspect-square w-40 max-w-full rounded-2xl border object-cover"
      style={{ borderColor: theme.BORDER_SOFT }}
    />
  );
}

export function renderInlineMd(line: string, keyPrefix: string, theme: CosmoPalette): React.ReactNode[] {
  const parts: React.ReactNode[] = [];
  const pushText = (text: string) => {
    if (!text) return;
    parts.push(stripStrayBoldMarkers(text));
  };
  INLINE_TOKEN.lastIndex = 0;
  let lastEnd = 0;
  let token: RegExpExecArray | null;
  let index = 0;
  while ((token = INLINE_TOKEN.exec(line)) !== null) {
    pushText(line.slice(lastEnd, token.index));
    const piece = token[0];
    index += 1;
    if (piece.startsWith('`')) {
      parts.push(
        <code
          key={`${keyPrefix}-code-${index}`}
          dir="ltr"
          className="px-1.5 py-0.5 rounded-md text-[0.85em] font-mono border inline-block"
          style={{
            background: theme.IS_DARK ? 'rgba(0,116,114,0.15)' : 'rgba(0,116,114,0.08)',
            borderColor: 'rgba(42,195,187,0.25)',
            color: theme.IS_DARK ? '#2AC3BB' : '#007472',
          }}
        >
          {piece.slice(1, -1)}
        </code>
      );
    } else if (piece.startsWith('![')) {
      const imageMatch = piece.match(/^!\[([^\]]*)\]\((\S+)(?:\s+"[^"]*")?\)$/);
      const alt = imageMatch ? imageMatch[1] : '';
      const src = imageMatch ? safeCosmoImageSrc(imageMatch[2]) : null;
      if (src) {
        parts.push(<CosmoInlineImage key={`${keyPrefix}-image-${index}`} src={src} alt={alt} theme={theme} />);
      } else {
        // Not a safe image destination: keep the old reading, a link carrying the alt text.
        const href = imageMatch ? safeCosmoHref(imageMatch[2]) : null;
        if (href) parts.push(<CosmoLink key={`${keyPrefix}-link-${index}`} href={href} label={alt || href} theme={theme} />);
        else pushText(alt);
      }
    } else if (piece.startsWith('[') || /^https?:\/\//.test(piece)) {
      const linkMatch = piece.startsWith('[') ? piece.match(/^\[([^\]]+)\]\(([^)]+)\)$/) : null;
      // A bare URL keeps its trailing sentence punctuation outside the link.
      const bare = linkMatch ? null : piece.replace(/[.,;:!?؟،؛]+$/, '');
      const label = linkMatch ? linkMatch[1] : (bare as string);
      const href = safeCosmoHref(linkMatch ? linkMatch[2] : (bare as string));
      if (!href) {
        pushText(label);
      } else if (isPdfUrl(href)) {
        // Same rule as audio: the member gets a card with open/download, not the raw signed link.
        parts.push(<CosmoPdfCard key={`${keyPrefix}-pdf-${index}`} href={href} label={label} theme={theme} />);
      } else if (isAudioUrl(href)) {
        // A sound file plays where it was mentioned. The link is not printed: a member asked for a
        // recording, not for a URL to copy, and a dead one puts the plain link back instead of an empty box.
        parts.push(<CosmoAudioLink key={`${keyPrefix}-audio-${index}`} href={href} label={label} theme={theme} />);
      } else {
        parts.push(<CosmoLink key={`${keyPrefix}-link-${index}`} href={href} label={label} theme={theme} />);
      }
      if (bare && bare.length < piece.length) pushText(piece.slice(bare.length));
    } else if (piece.startsWith('~~')) {
      parts.push(
        <s key={`${keyPrefix}-s-${index}`}>{piece.slice(2, -2)}</s>
      );
    } else if (piece.startsWith('==')) {
      parts.push(
        <span key={`${keyPrefix}-hl-${index}`} className="font-semibold" style={{ color: theme.IS_DARK ? '#2AC3BB' : '#007472' }}>
          {piece.slice(2, -2)}
        </span>
      );
    } else if (piece.startsWith('***')) {
      parts.push(
        <strong key={`${keyPrefix}-bi-${index}`} className="font-bold text-[#007472] dark:text-[#2AC3BB]">
          <em>{piece.slice(3, -3)}</em>
        </strong>
      );
    } else if (piece.startsWith('**')) {
      parts.push(
        <strong key={`${keyPrefix}-b-${index}`} className="font-bold text-[#007472] dark:text-[#2AC3BB]">
          {piece.slice(2, -2)}
        </strong>
      );
    } else {
      parts.push(
        <em key={`${keyPrefix}-i-${index}`} className="italic">
          {piece.slice(1, -1)}
        </em>
      );
    }
    lastEnd = token.index + piece.length;
  }
  pushText(line.slice(lastEnd));
  return parts;
}

export function CodeBlock({ content, lang, theme }: { content: string; lang?: string; theme: CosmoPalette }) {
  const [copyState, setCopyState] = useState<'idle' | 'copied' | 'error'>('idle');
  const copied = copyState === 'copied';
  const copyCode = async () => {
    try {
      if (!navigator.clipboard?.writeText) throw new Error('clipboard unavailable');
      await navigator.clipboard.writeText(content);
      setCopyState('copied');
    } catch {
      // Honest failure: never claim a copy that did not happen.
      setCopyState('error');
    }
    window.setTimeout(() => setCopyState('idle'), 2200);
  };
  return (
    <div
      dir="ltr"
      className="relative my-3 rounded-2xl overflow-hidden border shadow-md"
      style={{ borderColor: theme.BORDER, background: '#0b0f19' }}
    >
      <div
        className="flex items-center justify-between px-4 py-2 border-b"
        style={{ borderColor: 'rgba(255,255,255,0.08)', background: '#111827' }}
      >
        <span className="text-xs font-mono px-2 py-0.5 rounded text-slate-400 bg-slate-800/80">{lang || 'code'}</span>
        <button
          type="button"
          onClick={() => void copyCode()}
          aria-label={copied ? 'تم نسخ الكود' : copyState === 'error' ? 'تعذر نسخ الكود، حدّده وانسخه يدويًا' : 'نسخ الكود'}
          className="flex min-h-11 items-center gap-1.5 rounded-lg bg-slate-800 px-3 text-xs font-semibold text-slate-300 transition-colors duration-150 hover:bg-slate-700 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] cursor-pointer"
        >
          {copied ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <Copy className="w-3.5 h-3.5" />}
          <span aria-live="polite">{copied ? 'تم النسخ' : copyState === 'error' ? 'تعذر النسخ — حدّد الكود' : 'نسخ الكود'}</span>
        </button>
      </div>
      <pre className="select-text p-4 overflow-x-auto text-[13px] leading-relaxed font-mono text-slate-200">
        <code>{content}</code>
      </pre>
    </div>
  );
}

export function FormattedText({ text, fg, theme }: { text: string; fg: string; theme: CosmoPalette }) {
  const dailyLimit = parseDailyLimit(text);
  if (dailyLimit) {
    const rest = text.split('\n').filter(line => !parseDailyLimit(line)).join('\n').trim();
    return (
      <div dir="auto" className="w-full min-w-0">
        <CosmoDailyLimitState info={dailyLimit} theme={theme} />
        {rest ? <FormattedText text={rest} fg={fg} theme={theme} /> : null}
      </div>
    );
  }
  const blocks: { type: 'code' | 'text'; content: string; lang?: string }[] = [];
  const codeBlockRegex = /```([a-zA-Z0-9_-]*)\n([\s\S]*?)```/g;
  let lastEnd = 0;
  let m: RegExpExecArray | null;
  while ((m = codeBlockRegex.exec(text)) !== null) {
    if (m.index > lastEnd) blocks.push({ type: 'text', content: text.slice(lastEnd, m.index) });
    blocks.push({ type: 'code', content: m[2].replace(/\n$/, ''), lang: m[1] || undefined });
    lastEnd = codeBlockRegex.lastIndex;
  }
  if (lastEnd < text.length) blocks.push({ type: 'text', content: text.slice(lastEnd) });

  return (
    <div dir="auto" className="w-full min-w-0 select-text space-y-2 leading-7 text-[15px] pe-7 [overflow-wrap:anywhere]" style={{ color: fg }}>
      {blocks.map((block, blockIdx) => {
        if (block.type === 'code') {
          return <CodeBlock key={`code-${blockIdx}`} content={block.content} lang={block.lang} theme={theme} />;
        }

        // A bold label the model wrapped across two lines would keep both halves' asterisks on screen, because the
        // renderer works line by line. A line with an odd number of ** is carried into the next one until the bold
        // closes, which is how the same markdown reads anywhere else. Structural lines are never merged, and a stray
        // marker left alone is dropped by the inline renderer instead of printed.
        const rawLines = block.content.split('\n');
        const lines: string[] = [];
        let carried: string | null = null;
        const oddBold = (value: string) => (value.match(/\*\*/g) || []).length % 2 === 1;
        const isStructural = (value: string) => /^\s*(#{1,4} |\||- |> )/.test(value) || /^\s*\d+\.\s/.test(value);
        for (const raw of rawLines) {
          if (carried === null) {
            carried = raw;
          } else if (!isStructural(raw) && raw.trim()) {
            carried = `${carried} ${raw}`;
          } else {
            lines.push(carried);
            carried = raw;
          }
          if (!oddBold(carried)) {
            lines.push(carried);
            carried = null;
          }
        }
        if (carried !== null) lines.push(carried);
        const rendered: React.ReactNode[] = [];
        let i = 0;
        while (i < lines.length) {
          const line = lines[i];
          if (!line) {
            rendered.push(<br key={`br-${blockIdx}-${i}`} />);
            i++;
            continue;
          }

          const isTableSeparator = (row: string | undefined) => {
            if (!row || !row.includes('|')) return false;
            const cells = row
              .trim()
              .replace(/^\||\|$/g, '')
              .split('|')
              .map(cell => cell.trim());
            return cells.length >= 2 && cells.every(cell => /^:?-{3,}:?$/.test(cell));
          };

          if (line.includes('|') && isTableSeparator(lines[i + 1])) {
            const parseRow = (row: string) =>
              row
                .trim()
                .replace(/^\||\|$/g, '')
                .split('|')
                .map(c => c.trim());
            const header = parseRow(line);
            let r = i + 2;
            const rows: string[][] = [];
            while (r < lines.length && lines[r].includes('|')) {
              rows.push(parseRow(lines[r]));
              r++;
            }
            rendered.push(
              <div
                key={`table-${blockIdx}-${i}`}
                className="my-3 overflow-x-auto rounded-2xl border shadow-sm"
                style={{ borderColor: theme.BORDER }}
              >
                <table dir="rtl" className="w-full text-xs">
                  <thead style={{ background: theme.IS_DARK ? 'rgba(0,116,114,0.15)' : 'rgba(0,116,114,0.06)' }}>
                    <tr>
                      {header.map((h, hi) => (
                        <th key={hi} className="px-3.5 py-2.5 text-right font-bold" style={{ color: fg }}>
                          {renderInlineMd(h, `th-${i}-${hi}`, theme)}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {rows.map((row, ri) => (
                      <tr
                        key={ri}
                        style={{
                          borderTop: `1px solid ${theme.BORDER_SOFT}`,
                          background:
                            ri % 2 === 1
                              ? theme.IS_DARK
                                ? 'rgba(255,255,255,0.02)'
                                : 'rgba(0,0,0,0.015)'
                              : 'transparent',
                        }}
                      >
                        {row.map((cell, ci) => (
                          <td key={ci} className="px-3.5 py-2.5" style={{ color: theme.MUTED }}>
                            {renderInlineMd(cell, `td-${i}-${ri}-${ci}`, theme)}
                          </td>
                        ))}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            );
            i = r;
            continue;
          }

          if (line.startsWith('### ')) {
            rendered.push(
              <h4 key={`h4-${i}`} className="text-sm font-bold mt-3 mb-1" style={{ color: fg }}>
                {renderInlineMd(line.replace('### ', ''), `h4-${i}`, theme)}
              </h4>
            );
            i++;
            continue;
          }
          if (line.startsWith('## ') || line.startsWith('# ')) {
            rendered.push(
              <h3
                key={`h3-${i}`}
                className="text-base font-bold mt-4 mb-1.5 pb-1 border-b"
                style={{ color: fg, borderColor: theme.BORDER_SOFT }}
              >
                {renderInlineMd(line.replace(/^##? /, ''), `h3-${i}`, theme)}
              </h3>
            );
            i++;
            continue;
          }

          if (/^\s*(-{3,}|\*{3,}|_{3,})\s*$/.test(line)) {
            rendered.push(<hr key={`hr-${i}`} className="my-4 border-0 border-t" style={{ borderColor: theme.BORDER }} />);
            i++;
            continue;
          }
          if (line.startsWith('> ')) {
            rendered.push(
              <blockquote
                key={`q-${i}`}
                className="border-s-[3px] ps-3"
                style={{ borderColor: ACCENT, color: theme.MUTED }}
              >
                {renderInlineMd(line.slice(2), `q-${i}`, theme)}
              </blockquote>
            );
            i++;
            continue;
          }

          const isBullet = line.startsWith('- ') || line.startsWith('* ');
          const numberedMatch = line.match(/^(\d+)\.\s+(.*)/);
          const cleanLine = isBullet ? line.substring(2) : numberedMatch ? numberedMatch[2] : line;
          const parts = renderInlineMd(cleanLine, `l-${i}`, theme);

          if (isBullet) {
            rendered.push(
              <div key={`li-${i}`} className="relative">
                <span className="absolute -right-5 top-[0.62rem] shrink-0 w-1.5 h-1.5 rounded-full" style={{ background: ACCENT }} />
                <p>{parts}</p>
              </div>
            );
          } else if (numberedMatch) {
            rendered.push(
              <div key={`nli-${i}`} className="relative">
                <span
                  className="absolute -right-7 top-0.5 font-bold text-xs px-1.5 py-0.5 rounded-md"
                  style={{ background: 'rgba(0,116,114,0.12)', color: ACCENT }}
                >
                  {numberedMatch[1]}
                </span>
                <p>{parts}</p>
              </div>
            );
          } else {
            rendered.push(<p key={`p-${i}`}>{parts}</p>);
          }
          i++;
        }
        return <React.Fragment key={`block-${blockIdx}`}>{rendered}</React.Fragment>;
      })}
    </div>
  );
}
