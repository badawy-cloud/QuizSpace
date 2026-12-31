import React, { useRef, useState, useEffect } from 'react';
import gsap from 'gsap';
import {
  FileText,
  ShieldCheck,
  Pencil,
  Star,
  Check,
  Copy,
  RotateCcw,
  ThumbsUp,
  ThumbsDown,
  FileDown,
  Loader2,
} from 'lucide-react';
import { downloadCosmoFile } from '../../lib/cosmoFile';
import ProfileAvatar from '../ProfileAvatar';
import { CosmoPalette } from './CosmoPalette';
import { AssistantAvatar } from './CosmoAvatar';
import { FormattedText } from './CosmoMarkdown';
import { CosmoTypewriter } from './CosmoTypewriter';
import { QuizShowcaseCard, CreatedQuizMeta } from './CosmoQuizShowcase';
import { CosmoMode } from './CosmoModes';
import { CosmoToolChips, type CosmoToolChip, type CosmoUiAction } from './CosmoToolChips';
import { usePrefersReducedMotion } from '../../hooks/usePrefersReducedMotion';

const ASSISTANT_NAME_AR = 'كوزمو AI';
const ACCENT = '#007472';

/**
 * A user bubble image source that actually loads. Attachment payloads travel as raw base64 in
 * this app; a raw payload in <img src> is a broken-image icon, so anything that is not already
 * a URL/data/blob source is wrapped as one.
 */
export function cosmoBubbleImageSrc(image?: string): string | undefined {
  const src = String(image || '').trim();
  if (!src) return undefined;
  if (/^(?:data:|https?:|blob:)/i.test(src)) return src;
  return `data:image/png;base64,${src}`;
}

export interface Message {
  id: string;
  role: 'user' | 'assistant';
  text: string;
  image?: string;
  attachmentName?: string;
  attachmentSize?: string;
  timestamp: string;
  createdQuiz?: CreatedQuizMeta;
  mode?: CosmoMode;
  tools?: CosmoToolChip[];
  actions?: CosmoUiAction[];
  /** Set on a reply that just finished streaming: keep typing from this many characters instead of jumping to the end. */
  animateFrom?: number;
}

function MessageRowImpl({
  msg,
  index,
  copiedMsgId,
  onCopy,
  onStartQuiz,
  onRegenerate,
  onEditMessage,
  onAction,
  userPhoto,
  userInitial,
  theme,
  isAr,
}: {
  msg: Message;
  index: number;
  copiedMsgId: string | null;
  onCopy: (m: Message) => void;
  onStartQuiz?: (quizId: string) => void;
  onRegenerate?: (msg: Message) => void;
  onEditMessage?: (msg: Message) => void;
  onAction?: (action: CosmoUiAction) => void;
  userPhoto?: string;
  userInitial: string;
  theme: CosmoPalette;
  isAr: boolean;
}) {
  const rowRef = useRef<HTMLDivElement>(null);
  const reducedMotion = usePrefersReducedMotion();
  const [feedback, setFeedback] = useState<'liked' | 'disliked' | null>(null);
  const [pdfState, setPdfState] = useState<'idle' | 'busy' | 'error'>('idle');

  // Any Cosmo answer can be saved as a styled PDF: the title comes from its first heading, the body is the reply
  // itself, so the same markdown conventions (headings, callouts, tables) render in the file.
  const downloadPdf = async () => {
    if (pdfState === 'busy') return;
    const heading = /^#{1,6}\s+(.+)$/m.exec(msg.text)?.[1]
      ?.replace(/\*\*(.+?)\*\*/g, '$1')
      .replace(/`([^`]+)`/g, '$1')
      .trim()
      .slice(0, 80);
    setPdfState('busy');
    try {
      await downloadCosmoFile({ format: 'pdf', title: heading || 'رد كوزمو', content: msg.text });
      setPdfState('idle');
    } catch {
      // Fail soft: the reply stays on screen and the button says so briefly instead of breaking the chat.
      setPdfState('error');
      window.setTimeout(() => setPdfState('idle'), 2500);
    }
  };

  useEffect(() => {
    // Entrance once, on mount only (rows are keyed by message id): an index
    // shift from a new message must not replay every row above it, and
    // reduced motion gets the row in place at once.
    if (!rowRef.current || reducedMotion) return;
    const tween = gsap.from(rowRef.current, { y: 12, opacity: 0, duration: 0.32, ease: 'power2.out', clearProps: 'transform,opacity' });
    return () => { tween.kill(); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return (
    <div ref={rowRef} data-index={index} className="w-full">
      {msg.role === 'user' ? (
        <div dir="auto" className="group flex w-full min-w-0 items-end justify-end gap-2 max-w-2xl ml-auto sm:gap-3">
          <div
            className="px-4 py-2.5 rounded-[22px] rounded-br-md text-[15px] leading-7 border max-w-[94%] sm:max-w-full"
            style={{
              background: theme.IS_DARK
                ? 'linear-gradient(135deg, rgba(0,116,114,0.34), rgba(42,195,187,0.16))'
                : 'linear-gradient(135deg, rgba(0,116,114,0.10), rgba(42,195,187,0.07))',
              borderColor: theme.IS_DARK ? 'rgba(42,195,187,0.28)' : 'rgba(0,116,114,0.18)',
              color: theme.FG,
            }}
          >
            {cosmoBubbleImageSrc(msg.image) && (
              <div className="rounded-xl overflow-hidden mb-3 border max-w-sm" style={{ borderColor: theme.BORDER_SOFT }}>
                <img src={cosmoBubbleImageSrc(msg.image)} alt={msg.attachmentName || (isAr ? 'صورة مرفقة' : 'Attached image')} loading="lazy" decoding="async" className="w-full max-h-60 object-cover rounded-lg" />
              </div>
            )}
            {msg.attachmentName && (
              <div
                className="flex items-center gap-2 mb-2 px-3 py-2 rounded-xl text-xs font-semibold border shadow-xs"
                style={{
                  background: theme.IS_DARK ? 'rgba(0,116,114,0.18)' : 'rgba(0,116,114,0.08)',
                  borderColor: 'rgba(0,116,114,0.3)',
                  color: ACCENT,
                }}
              >
                <FileText className="w-4 h-4 shrink-0" />
                <span className="truncate max-w-[200px]">{msg.attachmentName}</span>
                <span className="ml-auto inline-flex items-center gap-1 text-xs px-2 py-0.5 rounded-full font-medium bg-emerald-500/10 text-emerald-400 border border-emerald-500/20">
                  <ShieldCheck className="w-3 h-3" />
                  {isAr ? 'مؤقت محلي ' : 'Local Temp '}
                </span>
              </div>
            )}
            <div className="whitespace-pre-wrap select-text">{msg.text}</div>
            <div className="flex items-center justify-end gap-2 mt-1 sm:mt-1.5">
              {onEditMessage && (
                <button
                  onClick={e => {
                    e.stopPropagation();
                    onEditMessage(msg);
                  }}
                  className="grid h-11 w-11 place-items-center rounded-md opacity-70 transition-colors cursor-pointer hover:bg-[#007472]/15 focus-visible:opacity-100 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] sm:h-8 sm:w-8 sm:opacity-0 sm:group-hover:opacity-100"
                  style={{ color: theme.MUTED }}
                  title={isAr ? 'تعديل الرسالة' : 'Edit message'}
                  aria-label={isAr ? 'تعديل الرسالة' : 'Edit message'}
                >
                  <Pencil className="w-3 h-3" />
                </button>
              )}
              <p className="text-xs font-medium opacity-60" style={{ color: theme.MUTED }}>
                {msg.timestamp}
              </p>
            </div>
          </div>
          <ProfileAvatar
            src={userPhoto}
            alt={userInitial}
            fallback={userInitial}
            className="h-7 w-7 rounded-full flex-shrink-0 border border-[#2AC3BB]/30 shadow-sm sm:h-8 sm:w-8"
            imageClassName="h-full w-full object-cover"
            fallbackClassName="text-sm font-semibold text-white"
          />
        </div>
      ) : (
        <div dir="auto" className="flex w-full min-w-0 items-start gap-2 sm:gap-3.5 max-w-3xl">
          <AssistantAvatar />
          <div className="flex-1 min-w-0">
            <div className="mb-1.5 flex items-center gap-2 sm:mb-2">
              <span className="text-sm font-bold tracking-wide" style={{ color: theme.FG }}>
                {ASSISTANT_NAME_AR}
              </span>
              <span
                className="flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs font-semibold shadow-sm"
                style={{
                  background: theme.IS_DARK ? 'rgba(238,131,97,0.16)' : 'rgba(238,131,97,0.1)',
                  borderColor: theme.IS_DARK ? 'rgba(238,131,97,0.38)' : 'rgba(196,90,52,0.28)',
                  color: theme.IS_DARK ? '#F3B79B' : '#B4552C',
                }}
              >
                <Star className="w-2.5 h-2.5" />
                {isAr ? 'مساعد دراسي' : 'Study assistant'}
              </span>
            </div>
            <div className="min-w-0 px-0.5 sm:px-1">
              <CosmoToolChips chips={msg.tools} actions={msg.actions} onAction={onAction} theme={theme} isAr={isAr} />
              {msg.animateFrom !== undefined ? (
                <CosmoTypewriter fullText={msg.text} theme={theme} isStreaming={false} startAt={msg.animateFrom} />
              ) : (
                <FormattedText text={msg.text} fg={theme.FG} theme={theme} />
              )}

              {/* If message generated a Quiz, render the Interactive Quiz Showcase */}
              {msg.createdQuiz && (
                <QuizShowcaseCard quiz={msg.createdQuiz} onStartQuiz={onStartQuiz} theme={theme} isAr={isAr} />
              )}
            </div>

            {/* Action Bar */}
            <div className="flex items-center gap-1.5 mt-2 px-1 flex-wrap">
              <button
                onClick={() => onCopy(msg)}
                className="flex min-h-11 items-center gap-1 rounded-lg px-2.5 text-xs font-medium transition-colors cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB]"
                onMouseEnter={e => ((e.currentTarget as HTMLElement).style.background = theme.HOVER)}
                onMouseLeave={e => ((e.currentTarget as HTMLElement).style.background = 'transparent')}
                style={{ color: copiedMsgId === msg.id ? '#10B981' : theme.MUTED }}
                title="نسخ الرد"
                aria-label="نسخ الرد"
              >
                {copiedMsgId === msg.id ? <Check className="w-3.5 h-3.5 text-emerald-400" /> : <Copy className="w-3.5 h-3.5" />}
                <span>{copiedMsgId === msg.id ? 'تم النسخ' : 'نسخ'}</span>
              </button>
              <button
                onClick={() => void downloadPdf()}
                disabled={pdfState === 'busy'}
                aria-busy={pdfState === 'busy'}
                className="flex min-h-11 items-center gap-1 rounded-lg px-2.5 text-xs font-medium transition-colors cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] disabled:cursor-wait disabled:opacity-70"
                onMouseEnter={e => ((e.currentTarget as HTMLElement).style.background = theme.HOVER)}
                onMouseLeave={e => ((e.currentTarget as HTMLElement).style.background = 'transparent')}
                style={{ color: pdfState === 'error' ? '#EF4444' : theme.MUTED }}
                title="تحميل PDF"
                aria-label="تحميل PDF"
              >
                {pdfState === 'busy' ? <Loader2 className="w-3.5 h-3.5 motion-safe:animate-spin" /> : <FileDown className="w-3.5 h-3.5" />}
                <span>{pdfState === 'busy' ? 'بيتجهّز...' : pdfState === 'error' ? 'تعذر التحميل' : 'تحميل PDF'}</span>
              </button>
              {onRegenerate && (
                <button
                  onClick={() => onRegenerate(msg)}
                  className="flex min-h-11 items-center gap-1 rounded-lg px-2.5 text-xs font-medium transition-colors cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB]"
                  onMouseEnter={e => ((e.currentTarget as HTMLElement).style.background = theme.HOVER)}
                  onMouseLeave={e => ((e.currentTarget as HTMLElement).style.background = 'transparent')}
                  style={{ color: theme.MUTED }}
                  title={isAr ? 'إعادة التوليد' : 'Regenerate'}
                  aria-label={isAr ? 'إعادة التوليد' : 'Regenerate'}
                >
                  <RotateCcw className="w-3.5 h-3.5" />
                  <span>{isAr ? 'إعادة توليد' : 'Retry'}</span>
                </button>
              )}
              <button
                aria-pressed={feedback === 'liked'}
                onClick={() => setFeedback(f => (f === 'liked' ? null : 'liked'))}
                className="grid h-11 w-11 place-items-center rounded-lg transition-colors cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB]"
                onMouseEnter={e => ((e.currentTarget as HTMLElement).style.background = theme.HOVER)}
                onMouseLeave={e => ((e.currentTarget as HTMLElement).style.background = 'transparent')}
                style={{ color: feedback === 'liked' ? (theme.IS_DARK ? '#F3B79B' : '#B4552C') : theme.MUTED }}
                title="مفيد"
                aria-label="مفيد"
              >
                <ThumbsUp className="w-3.5 h-3.5" />
              </button>
              <button
                aria-pressed={feedback === 'disliked'}
                onClick={() => setFeedback(f => (f === 'disliked' ? null : 'disliked'))}
                className="grid h-11 w-11 place-items-center rounded-lg transition-colors cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB]"
                onMouseEnter={e => ((e.currentTarget as HTMLElement).style.background = theme.HOVER)}
                onMouseLeave={e => ((e.currentTarget as HTMLElement).style.background = 'transparent')}
                style={{ color: feedback === 'disliked' ? '#EF4444' : theme.MUTED }}
                title="غير مفيد"
                aria-label="غير مفيد"
              >
                <ThumbsDown className="w-3.5 h-3.5" />
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export const MessageRow = React.memo(MessageRowImpl);
export default MessageRow;
